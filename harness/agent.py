from __future__ import annotations;import json;from dataclasses import dataclass,field;from pathlib import Path;from typing import Any;from.distiller import DistillConfig,DistillResult,ModelCard,WorkDistiller;from.version import PRODUCT_NAME,PRODUCT_VERSION;from.work_trace import WorkHarness,WorkLog,WorkTrace
@dataclass
class AgentInfo:equation:str='agent = model + harness';product:str=PRODUCT_NAME;version:str=PRODUCT_VERSION;teacher_kind:str='';teacher_model:str='';model_card:dict=field(default_factory=dict);active_pointer:str='';work_traces:int=0;has_own_model:bool=False
class TangramAgent:
	def __init__(self,distiller:WorkDistiller,*,models_root:str|Path='models',work_log:WorkLog|None=None)->None:self.distiller=distiller;self.models_root=Path(models_root);self.work_log=work_log or distiller.work_log;self.harness=WorkHarness(distiller.teacher,self.work_log);(self._card):ModelCard|None=None
	@classmethod
	def for_local_base(cls,base_model:str,*,models_root:str|Path='models',config:DistillConfig|None=None)->'TangramAgent':d=WorkDistiller.from_local_base(base_model,models_root=models_root,config=config);return cls(d,models_root=models_root)
	@classmethod
	def for_api(cls,*,api_base:str='',api_key:str='',api_model:str='',models_root:str|Path='models',config:DistillConfig|None=None,student_base:str='')->'TangramAgent':d=WorkDistiller.from_api(api_base=api_base,api_key=api_key,api_model=api_model,models_root=models_root,config=config,student_base=student_base);return cls(d,models_root=models_root)
	@classmethod
	def for_teacher(cls,teacher,*,models_root:str|Path='models',config:DistillConfig|None=None,student_base:str='')->'TangramAgent':d=WorkDistiller(teacher,models_root=models_root,config=config,student_base=student_base);return cls(d,models_root=models_root,student_base=base_model)
	def work(self,task:str,*,accept:bool=True,corrected:str='')->WorkTrace:
		trace=self.harness.run_task(task)
		if accept:self.harness.accept(trace,corrected)
		else:self.harness.reject(trace)
		return trace
	def train(self,traces:list[WorkTrace]|None=None)->DistillResult:
		result=self.distiller.run(traces)
		if result.ok:self._card=result.model_card
		return result
	def load_active(self)->ModelCard|None:
		cards=sorted((self.models_root/'cards').glob('*.model_card.json'))
		if not cards:return None
		try:data=json.loads(cards[-1].read_text(encoding='utf-8'));self._card=ModelCard(**{k:data[k]for k in ModelCard.__dataclass_fields__ if k in data});return self._card
		except(json.JSONDecodeError,OSError,TypeError):return None
	@property
	def model_card(self)->ModelCard|None:return self._card or self.load_active()
	def describe(self)->dict[str,Any]:info=self.distiller.teacher.info();card=self.model_card;return{'equation':'agent = model + harness','product':PRODUCT_NAME,'version':PRODUCT_VERSION,'model':{'has_own_model':card is not None,'card':card.name if card else'','active_pointer':str(self.distiller.active_json),'samples':card.samples if card else 0},'harness':{'teacher_kind':info.kind,'teacher_model':info.model,'work_traces':self.work_log.count()}}
	def info(self)->AgentInfo:d=self.describe();return AgentInfo(teacher_kind=d['harness']['teacher_kind'],teacher_model=d['harness']['teacher_model'],model_card={'name':d['model']['card'],'samples':d['model']['samples']},active_pointer=d['model']['active_pointer'],work_traces=d['harness']['work_traces'],has_own_model=d['model']['has_own_model'])
