from __future__ import annotations;import json;import logging;import os;import time;from dataclasses import asdict,dataclass,field;from pathlib import Path;from typing import Any;from.version import PRODUCT_NAME,PRODUCT_VERSION;from.work_trace import WorkLog,WorkTrace,traces_to_sft;logger=logging.getLogger(__name__)
@dataclass
class DistillConfig:epochs:int=8;lr:float=.0002;model_name:str='my-agent';promote:bool=True;min_samples:int=1;seed_tasks:list[str]=field(default_factory=list)
@dataclass
class ModelCard:name:str;version:str;equation:str='agent = model + harness';teacher:dict=field(default_factory=dict);base_model:str='';samples:int=0;metrics:dict=field(default_factory=dict);artifacts:dict=field(default_factory=dict);dataset:str='';active_pointer:str='';created_at:str=field(default_factory=lambda:time.strftime('%Y-%m-%dT%H:%M:%S'))
@dataclass
class DistillResult:
	ok:bool;model_card:ModelCard|None=None;error:str='';stages:list[str]=field(default_factory=list)
	def to_dict(self)->dict[str,Any]:return{'ok':self.ok,'error':self.error,'stages':self.stages,'model_card':asdict(self.model_card)if self.model_card else None}
class WorkDistiller:
	def __init__(self,teacher,*,models_root:str|Path='models',config:DistillConfig|None=None,work_log:WorkLog|None=None,student_base:str='')->None:self.teacher=teacher;self.models_root=Path(models_root);self.student_base=student_base;self.config=config or DistillConfig();self.work_log=work_log or WorkLog(self.models_root/'work'/'traces.jsonl');self.active_json=self.models_root/'active.json'
	@classmethod
	def from_local_base(cls,base_model:str,*,models_root:str|Path='models',config:DistillConfig|None=None)->'WorkDistiller':from.teachers import teacher_from_source;teacher=teacher_from_source('local',base_model=base_model,models_root=str(models_root));return cls(teacher,models_root=models_root,config=config,student_base=base_model)
	@classmethod
	def from_api(cls,*,api_base:str='',api_key:str='',api_model:str='',models_root:str|Path='models',config:DistillConfig|None=None,student_base:str='')->'WorkDistiller':from.teachers import teacher_from_source;teacher=teacher_from_source('api',api_base=api_base,api_key=api_key,api_model=api_model);return cls(teacher,models_root=models_root,config=config,student_base=student_base)
	def run(self,traces:list[WorkTrace]|None=None)->DistillResult:
		stages:list[str]=[]
		try:
			all_traces=list(traces or[])+self.work_log.load();sft=traces_to_sft(all_traces)
			if len(sft)<self.config.min_samples:return DistillResult(False,error=f"可用工作轨迹不足：需要 >= {self.config.min_samples} 条，实际 {len(sft)} 条。请先在 harness 里完成并采纳工作，或导入真实工作日志（不空训、不伪造样本）",stages=stages)
			dataset_path=self._write_dataset(sft);stages.append(f"dataset:{dataset_path}:{len(sft)}");release=getattr(self.teacher,'release',None)
			if callable(release):release()
			else:import gc;gc.collect()
			summary=self._train(sft);metrics=summary.get('metrics',{});stages.append(f"train:{metrics.get('backend','unknown')}");ckpt=self._find_checkpoint(summary);merge=self._merge(ckpt);stages.append(f"merge:{merge['model_dir']}")
			if self.config.promote:self._promote(merge['marker']);stages.append('promoted')
			card=self._write_card(sft,metrics,merge,dataset_path);stages.append(f"card:{card.artifacts.get('card','')}");return DistillResult(True,model_card=card,stages=stages)
		except Exception as exc:logger.exception('工作蒸馏失败');return DistillResult(False,error=f"{type(exc).__name__}: {exc}",stages=stages)
	def _write_dataset(self,sft:list[dict])->str:
		d=self.models_root/'datasets';d.mkdir(parents=True,exist_ok=True);p=d/f"work_sft_{time.strftime('%Y%m%d%H%M%S')}.jsonl"
		with p.open('w',encoding='utf-8')as fh:
			for row in sft:fh.write(json.dumps(row,ensure_ascii=False)+'\n')
		return str(p.resolve())
	def _train(self,sft:list[dict])->dict:from training.pipeline import QLoRAJob,QLoRAConfig,SFTTrace;base=self._base_path();job=QLoRAJob(self.models_root,QLoRAConfig(epochs=max(1,self.config.epochs),lr=self.config.lr,base_model=base),base_model=base);traces=[SFTTrace(prompt=r['prompt'],completion=r['completion'])for r in sft];return job.run(traces=traces)
	@staticmethod
	def _find_checkpoint(summary:dict)->str:
		ckpt=summary.get('metrics',{}).get('checkpoint','')
		if ckpt and Path(ckpt).is_dir()and(Path(ckpt)/'adapter_model.safetensors').is_file():return ckpt
		raise RuntimeError('训练未产出真实 PEFT LoRA 权重')
	def _merge(self,ckpt:str)->dict:from training.pipeline import MergeJob;base=self._base_path();marker=MergeJob(self.models_root).merge(ckpt,base);meta=json.loads(Path(marker).read_text(encoding='utf-8'));return{'marker':marker,'model_dir':meta['real_artifact'],'real_artifact':meta['real_artifact'],'adapter':ckpt}
	def _base_path(self)->str:
		raw=self.student_base or os.environ.get('TANGRAM_MODEL','')
		if not raw:raise RuntimeError('真实 LoRA 蒸馏需要本地下载的学生基座：传 --base 或设置 TANGRAM_MODEL（API 教师仅负责生成标签）')
		p=Path(raw)
		if p.is_dir():return str(p.resolve())
		from.base_model import BaseModelManager;return str(BaseModelManager(self.models_root).resolve(raw))
	def _promote(self,marker:str)->None:from training.pipeline import Promoter;active=self.models_root/'active.json';active.parent.mkdir(parents=True,exist_ok=True);Promoter(active).promote(marker,kind='chat');self.active_json=active
	def _write_card(self,sft:list[dict],metrics:dict,merge:dict,dataset_path:str)->ModelCard:info=self.teacher.info();cards=self.models_root/'cards';cards.mkdir(parents=True,exist_ok=True);card_path=cards/f"{self.config.model_name}-{int(time.time())}.model_card.json";card=ModelCard(name=self.config.model_name,version=PRODUCT_VERSION,teacher=asdict(info),base_model=self._base_path(),samples=len(sft),metrics=metrics,artifacts={'adapter':merge['adapter'],'merged_weights':merge['real_artifact'],'merge_manifest':merge['marker'],'card':str(card_path.resolve())},dataset=dataset_path,active_pointer=str(self.active_json.resolve()));payload=asdict(card);payload['product']=PRODUCT_NAME;card_path.write_text(json.dumps(payload,ensure_ascii=False,indent=2),encoding='utf-8');return card
