from __future__ import annotations;import json,os,time;from dataclasses import dataclass;from pathlib import Path;from typing import Sequence;__all__=['TrainingError','QLoRAConfig','SFTTrace','QLoRAJob','MergeJob','Promoter','load_adapter']
class TrainingError(RuntimeError):pass
@dataclass
class QLoRAConfig:
	epochs:int=2;lr:float=.0001;rank:int=8;max_len:int=192;batch_size:int=4;threads:int=4;bf16:bool=True;seed:int=20261226;base_model:str=''
	def __post_init__(self)->None:
		if self.epochs<1 or self.lr<=0 or self.rank<1:raise TrainingError('epochs/rank 必须 >= 1 且 lr > 0')
@dataclass
class SFTTrace:prompt:str;completion:str
def _atomic_json(path:Path,payload:dict)->None:path.parent.mkdir(parents=True,exist_ok=True);tmp=path.with_suffix(path.suffix+'.tmp');tmp.write_text(json.dumps(payload,ensure_ascii=False,indent=2)+'\n',encoding='utf-8');os.replace(tmp,path)
class QLoRAJob:
	def __init__(self,models_root:str|Path,config:QLoRAConfig|None=None,base_model:str='')->None:self.models_root=Path(models_root);self.config=config or QLoRAConfig();self.base_model=base_model or self.config.base_model or os.environ.get('TANGRAM_MODEL','');self.adapter_dir=self.models_root/'adapters';self.adapter_dir.mkdir(parents=True,exist_ok=True)
	def run(self,epochs:int|None=None,lr:float|None=None,traces:Sequence[SFTTrace]|None=None)->dict:
		from.lora_sft import train_lora;cleaned=[SFTTrace(str(r.prompt).strip(),str(r.completion).strip())for r in traces or[]if str(r.prompt).strip()and str(r.completion).strip()]
		if len(cleaned)<2:raise TrainingError('真实 LoRA 训练至少需要 2 条非空样本')
		base=self.base_model
		if not base or not(Path(base).is_dir()and(Path(base)/'config.json').is_file()):raise TrainingError(f"未找到可加载的本地学生基座目录：{base or'(未指定)'}")
		stamp=time.strftime('%Y%m%d%H%M%S');data_path=self.models_root/'datasets'/f"sft_{stamp}_{os.getpid()}.jsonl";data_path.parent.mkdir(parents=True,exist_ok=True);data_path.write_text(''.join(json.dumps({'prompt':r.prompt,'completion':r.completion},ensure_ascii=False)+'\n'for r in cleaned),encoding='utf-8');out=self.adapter_dir/f"lora_{stamp}_{os.getpid()}";metrics=train_lora(base=base,data=str(data_path),out=str(out),epochs=int(epochs or self.config.epochs),lr=float(lr or self.config.lr),rank=self.config.rank,batch_size=self.config.batch_size,max_len=self.config.max_len,threads=self.config.threads,seed=self.config.seed,bf16=self.config.bf16);metrics['checkpoint']=str(out.resolve());log=out/'training_log.json';_atomic_json(log,{'metrics':{k:v for(k,v)in metrics.items()if k!='loss_curve'}});return{'metrics':metrics,'artifacts':{'checkpoint':str(out.resolve()),'training_log':str(log.resolve())}}
def load_adapter(path:str|Path)->dict:
	p=Path(path);d=p if p.is_dir()else p.parent;cfg=d/'adapter_config.json';weights=d/'adapter_model.safetensors'
	if not cfg.is_file()or not weights.is_file():raise TrainingError(f"真实 LoRA 适配器目录不完整：{d}")
	manifest=json.loads((d/'manifest.json').read_text(encoding='utf-8'))if(d/'manifest.json').is_file()else{};metrics=json.loads((d/'metrics.json').read_text(encoding='utf-8'))if(d/'metrics.json').is_file()else{};return{'format':'peft-lora','path':str(d.resolve()),'config':json.loads(cfg.read_text(encoding='utf-8')),'manifest':manifest,'metrics':metrics}
class MergeJob:
	def __init__(self,models_root:str|Path)->None:self.models_root=Path(models_root);self.merged_dir=self.models_root/'merged';self.merged_dir.mkdir(parents=True,exist_ok=True)
	def merge(self,ckpt:str,base:str|Path='')->str:
		import torch;from.lora_sft import base_fingerprint;from peft import PeftModel;from transformers import AutoModelForCausalLM,AutoTokenizer;adapter=load_adapter(Path(ckpt));base_path=Path(base or adapter['metrics'].get('base',''))
		if not(base_path.is_dir()and(base_path/'config.json').is_file()):raise TrainingError(f"合并需要真实基座目录：{base_path}")
		expected=adapter['manifest'].get('base_fingerprint')
		if expected:
			if base_fingerprint(str(base_path))!=expected:raise TrainingError('基座指纹与适配器清单不一致，拒绝合并')
		stamp=time.strftime('%Y%m%d%H%M%S');out=self.merged_dir/f"persona_model_{stamp}_{os.getpid()}";out.mkdir(parents=True,exist_ok=False);model=AutoModelForCausalLM.from_pretrained(str(base_path),local_files_only=True,dtype=torch.float32);model=PeftModel.from_pretrained(model,adapter['path'],is_trainable=False);merged=model.merge_and_unload().to(torch.bfloat16);merged.save_pretrained(str(out),safe_serialization=True);AutoTokenizer.from_pretrained(adapter['path'],local_files_only=True).save_pretrained(str(out));del merged,model;meta={'format':'hf-bf16-merged','real_artifact':str(out.resolve()),'base':str(base_path.resolve()),'base_fingerprint':base_fingerprint(str(base_path)),'adapter':adapter['path'],'created_at':stamp};marker=out/'merge.json';_atomic_json(marker,meta);return str(marker.resolve())
class Promoter:
	def __init__(self,active_path:str|Path)->None:self.active_path=Path(active_path)
	def promote(self,gguf_marker:str,kind:str='chat')->dict:
		marker=Path(gguf_marker)
		if not marker.is_file():raise TrainingError(f"晋升失败：合并清单不存在 {marker}")
		meta=json.loads(marker.read_text(encoding='utf-8'));model_dir=Path(str(meta.get('real_artifact')or''))
		if not(model_dir.is_dir()and(model_dir/'config.json').is_file()):raise TrainingError('晋升失败：合并模型目录不存在')
		payload={'schema_version':'1.0.0','product':'tangram-agent','kind':kind,'model_dir':str(model_dir.resolve()),'real_artifact':str(model_dir.resolve()),'adapter':meta.get('adapter',''),'base':meta.get('base',''),'base_fingerprint':meta.get('base_fingerprint',''),'format':'hf-bf16-merged','promoted_at':time.strftime('%Y-%m-%dT%H:%M:%S')};_atomic_json(self.active_path,payload);return payload
