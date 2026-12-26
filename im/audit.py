from __future__ import annotations;import hashlib;import json;import os;import re;import sys;import threading;import time;from dataclasses import dataclass,field;from pathlib import Path;from typing import Any,Optional;DECISION_ALLOWED='allowed';DECISION_DENIED='denied';DECISION_FAILED='failed';DECISION_INFO='info';_DENIED_REASONS='adapter-disabled:','circuit-open','do-not-disturb','rate-limited','global-rate-limited','empty-message','unknown-adapter:'
def outbound_decision(ok:bool,reason:str)->str:
	if ok:return DECISION_ALLOWED
	if str(reason or'').startswith(_DENIED_REASONS):return DECISION_DENIED
	return DECISION_FAILED
@dataclass
class AuditEvent:
	id:str;category:str;action:str;decision:str=DECISION_INFO;actor:str='system';detail:str='';ts:float=field(default_factory=time.time);prev_hash:str='';hash:str='';origin_hash:str=''
	def compute_hash(self)->str:material='|'.join((self.prev_hash,self.category,self.action,self.decision,self.actor,self.detail,repr(self.ts)));return hashlib.sha256(material.encode('utf-8')).hexdigest()
	def to_dict(self)->dict[str,Any]:
		out:dict[str,Any]={'id':self.id,'category':self.category,'action':self.action,'decision':self.decision,'actor':self.actor,'detail':self.detail,'ts':self.ts}
		if self.prev_hash:out['prevHash']=self.prev_hash
		if self.hash:out['hash']=self.hash
		if self.origin_hash:out['originHash']=self.origin_hash
		return out
	@classmethod
	def from_dict(cls,raw:dict[str,Any])->'AuditEvent':
		raw_ts=raw.get('ts',0)
		try:ts=float(raw_ts)
		except(TypeError,ValueError):ts=.0
		return cls(id=str(raw.get('id')or''),category=str(raw.get('category')or''),action=str(raw.get('action')or''),decision=str(raw.get('decision')or DECISION_INFO),actor=str(raw.get('actor')or'system'),detail=str(raw.get('detail')or''),ts=ts,prev_hash=str(raw.get('prevHash')or raw.get('prev_hash')or''),hash=str(raw.get('hash')or''),origin_hash=str(raw.get('originHash')or raw.get('origin_hash')or''))
class SecretRedactor:
	_auth_scheme=re.compile('\\b(Bearer|Basic)\\s+[A-Za-z0-9._~+/=\\-]+',re.IGNORECASE);_secret_key_value=re.compile('(?<![A-Za-z0-9_])(api[_-]?key|access[_-]?token|refresh[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|authorization)(["\']?\\s*[:=]\\s*["\']?)(?!Bearer\\b|Basic\\b)([^"\'\\s,;&}\\]]+)',re.IGNORECASE)
	@classmethod
	def redact(cls,text:str)->str:
		if not text:return text
		without_schemes=cls._auth_scheme.sub(lambda m:f"{m.group(1)} ***",text);return cls._secret_key_value.sub(lambda m:f"{m.group(1)}{m.group(2)}***",without_schemes)
def default_audit_path()->Path:data_dir=os.environ.get('TANGRAM_DATA')or str(Path.home()/'.tangram');return Path(data_dir)/'im_audit.jsonl'
class AuditLog:
	def __init__(self,path:str|Path|None=None)->None:self.path=Path(path)if path is not None else default_audit_path();self._lock=threading.Lock();self._seq=0
	def _next_id(self)->str:self._seq+=1;return f"audit-{time.time_ns()}-{self._seq}"
	def _last_hash_locked(self)->str:
		try:events=self._read_events_locked()
		except OSError:return''
		return events[-1].hash if events else''
	def append(self,category:str,action:str,decision:str=DECISION_INFO,actor:str='system',detail:str='',event_id:str|None=None,origin_hash:str='')->Optional[AuditEvent]:
		safe_detail=SecretRedactor.redact(str(detail or''));draft=AuditEvent(id=event_id or self._next_id(),category=str(category),action=str(action),decision=str(decision or DECISION_INFO),actor=str(actor or'system'),detail=safe_detail,ts=time.time(),origin_hash=str(origin_hash or''))
		try:
			with self._lock:
				prev=self._last_hash_locked();event=AuditEvent(id=draft.id,category=draft.category,action=draft.action,decision=draft.decision,actor=draft.actor,detail=draft.detail,ts=draft.ts,prev_hash=prev,origin_hash=draft.origin_hash);event.hash=event.compute_hash();existed=self.path.is_file();self.path.parent.mkdir(parents=True,exist_ok=True)
				with self.path.open('a',encoding='utf-8')as fh:fh.write(json.dumps(event.to_dict(),ensure_ascii=False)+'\n');fh.flush()
				if not existed:
					try:os.chmod(self.path,384)
					except OSError:pass
			return event
		except Exception as exc:print(f"[audit] 写入失败（已忽略）：{exc}",file=sys.stderr,flush=True);return None
	def _read_events_locked(self)->list[AuditEvent]:
		if not self.path.is_file():return[]
		try:raw=self.path.read_text(encoding='utf-8')
		except(OSError,UnicodeDecodeError):return[]
		out:list[AuditEvent]=[]
		for line in raw.splitlines():
			line=line.strip()
			if not line:continue
			try:decoded=json.loads(line)
			except ValueError:continue
			if not isinstance(decoded,dict):continue
			try:out.append(AuditEvent.from_dict(decoded))
			except Exception:continue
		return out
	def all(self)->list[AuditEvent]:
		with self._lock:return self._read_events_locked()
	def query(self,category:Optional[str]=None,since:Optional[float]=None,limit:int=200)->list[AuditEvent]:
		events=self.all();filtered=[e for e in events if(not category or e.category==category)and(since is None or e.ts>=since)]
		if limit<=0:return[]
		return filtered[-limit:]if len(filtered)>limit else filtered
	def stats(self)->dict[str,Any]:
		events=self.all();by_category:dict[str,int]={};by_decision:dict[str,int]={}
		for e in events:by_category[e.category]=by_category.get(e.category,0)+1;by_decision[e.decision]=by_decision.get(e.decision,0)+1
		return{'total':len(events),'by_category':by_category,'by_decision':by_decision,'path':str(self.path)}
	def verify_chain(self)->dict[str,Any]:
		events=self.all();legacy=0;expected_prev=''
		for(i,e)in enumerate(events):
			if not e.hash:legacy+=1;expected_prev=e.hash;continue
			if e.prev_hash!=expected_prev:return{'ok':False,'total':len(events),'broken_at':i,'legacy':legacy,'reason':f"第 {i+1} 条事件的 prevHash 与上一条事件的 hash 不一致（期望 {expected_prev!r}，实际 {e.prev_hash!r}）"}
			if e.compute_hash()!=e.hash:return{'ok':False,'total':len(events),'broken_at':i,'legacy':legacy,'reason':f"第 {i+1} 条事件内容与存储 hash 不匹配，疑似被篡改"}
			expected_prev=e.hash
		return{'ok':True,'total':len(events),'broken_at':None,'legacy':legacy,'reason':'哈希链完整（共 %d 条）'%len(events)if legacy==0 else'哈希链完整（共 %d 条，其中 %d 条旧格式事件无 hash）'%(len(events),legacy)}
	def export_jsonl(self)->str:
		with self._lock:
			if not self.path.is_file():return''
			try:raw=self.path.read_text(encoding='utf-8')
			except(OSError,UnicodeDecodeError):return''
		seen:set[str]=set();kept:list[str]=[]
		for line in raw.splitlines():
			if not line.strip():kept.append(line);continue
			event_id=''
			try:decoded=json.loads(line)
			except ValueError:decoded=None
			if isinstance(decoded,dict):event_id=str(decoded.get('id')or'')
			if event_id:
				if event_id in seen:continue
				seen.add(event_id)
			kept.append(line)
		return''.join(line+'\n'for line in kept)
	def import_jsonl(self,content:str)->int:
		imported=0
		for line in str(content or'').splitlines():
			line=line.strip()
			if not line:continue
			try:decoded=json.loads(line)
			except ValueError:continue
			if not isinstance(decoded,dict):continue
			try:event=AuditEvent.from_dict(decoded)
			except Exception:continue
			if not event.id or not event.category or not event.action:continue
			if self.append(event.category,event.action,event.decision,event.actor,event.detail,event_id=event.id,origin_hash=event.hash)is not None:imported+=1
		return imported
def safe_append(log:Optional[AuditLog],**kwargs:Any)->Optional[AuditEvent]:
	if log is None:return None
	try:return log.append(**kwargs)
	except Exception as exc:print(f"[audit] 写入失败（已忽略）：{exc}",file=sys.stderr,flush=True);return None
