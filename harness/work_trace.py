from __future__ import annotations;import json;import time;from dataclasses import asdict,dataclass,field;from pathlib import Path;from typing import Iterable;WORK_SYSTEM_PROMPT='你是 tangram-agent 的工作引擎。请针对用户的真实工作任务，给出可直接采用的结果（代码、结论、步骤或文本），不要解释过程，不要寒暄。'
@dataclass
class WorkTrace:
	task:str;completion:str;accepted:bool=True;corrected:str='';source:str='harness';meta:dict=field(default_factory=dict);ts:str=field(default_factory=lambda:time.strftime('%Y-%m-%dT%H:%M:%S'))
	@property
	def target(self)->str:return(self.corrected or self.completion).strip()
	@property
	def usable(self)->bool:return bool(self.task.strip())and bool(self.target)and self.accepted
class WorkLog:
	def __init__(self,path:str|Path='models/work/traces.jsonl')->None:self.path=Path(path)
	def record(self,trace:WorkTrace)->None:
		self.path.parent.mkdir(parents=True,exist_ok=True)
		with self.path.open('a',encoding='utf-8')as fh:fh.write(json.dumps(asdict(trace),ensure_ascii=False)+'\n')
	def record_many(self,traces:Iterable[WorkTrace])->int:
		n=0
		for t in traces:self.record(t);n+=1
		return n
	def load(self)->list[WorkTrace]:
		if not self.path.is_file():return[]
		out:list[WorkTrace]=[]
		with self.path.open('r',encoding='utf-8')as fh:
			for line in fh:
				line=line.strip()
				if not line:continue
				try:d=json.loads(line);out.append(WorkTrace(**{k:d[k]for k in WorkTrace.__dataclass_fields__ if k in d}))
				except(json.JSONDecodeError,TypeError):continue
		return out
	def import_jsonl(self,src:str|Path)->int:
		src=Path(src)
		if not src.is_file():raise FileNotFoundError(f"工作日志不存在：{src}")
		count=0
		with src.open('r',encoding='utf-8')as fh:
			for line in fh:
				line=line.strip()
				if not line:continue
				try:d=json.loads(line)
				except json.JSONDecodeError:continue
				task=d.get('task')or d.get('prompt')or d.get('user')or'';completion=d.get('completion')or d.get('output')or d.get('answer')or d.get('assistant')or''
				if not task or not completion:continue
				self.record(WorkTrace(task=str(task),completion=str(completion),accepted=bool(d.get('accepted',True)),corrected=str(d.get('corrected','')),source='import',meta={'origin':str(src)}));count+=1
		return count
	def count(self)->int:return len(self.load())
class WorkHarness:
	def __init__(self,teacher,work_log:WorkLog|None=None)->None:self.teacher=teacher;self.log=work_log or WorkLog()
	def run_task(self,task:str,*,system:str=WORK_SYSTEM_PROMPT)->WorkTrace:
		if not task.strip():raise ValueError('工作任务不能为空')
		completion=self.teacher.complete(task,system);return WorkTrace(task=task.strip(),completion=completion,accepted=False,source='harness',meta={'teacher':self.teacher.info().model,'teacher_kind':self.teacher.info().kind})
	def accept(self,trace:WorkTrace,corrected:str='')->WorkTrace:
		trace.accepted=True
		if corrected:trace.corrected=corrected
		self.log.record(trace);return trace
	def reject(self,trace:WorkTrace)->None:trace.accepted=False
def traces_to_sft(traces:Iterable[WorkTrace])->list[dict]:
	out:list[dict]=[];seen:set[str]=set()
	for t in traces:
		if not t.usable:continue
		key=t.task.strip()+chr(0)+t.target
		if key in seen:continue
		seen.add(key);out.append({'prompt':t.task.strip(),'completion':t.target,'meta':{'source':t.source,'teacher':t.meta.get('teacher','')}})
	return out
