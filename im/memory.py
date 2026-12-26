from __future__ import annotations;import json;import os;import re;import sys;import threading;import time;from dataclasses import dataclass,field;from pathlib import Path;from typing import Any,Optional;from.audit import AuditLog,SecretRedactor,safe_append;__all__=['Fact','MemoryStore','SCOPE_PRIVATE','SCOPE_SHARED','contains_secret','default_memory_path'];SCOPE_PRIVATE='private';SCOPE_SHARED='shared';_MAX_POINT_CHARS=120;_MAX_POINTS_PER_SESSION=20;_MAX_FACT_CHARS=2000;_MAX_FACTS=5000;_BARE_TOKEN=re.compile('\\b(?:sk-[A-Za-z0-9-]{8,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|glpat-[A-Za-z0-9_-]{10,})\\b')
def contains_secret(text:str)->bool:
	if not text:return False
	if SecretRedactor.redact(text)!=text:return True
	return bool(_BARE_TOKEN.search(text))
def default_memory_path()->Path:data_dir=os.environ.get('TANGRAM_DATA')or str(Path.home()/'.tangram');return Path(data_dir)/'memory_layers.json'
def _query_terms(query:str)->list[str]:raw=re.split('[^0-9a-z_\\u4e00-\\u9fff]+',query);return[t for t in(part.strip()for part in raw)if t]
def _cjk_grams(term:str)->list[str]:
	grams:list[str]=[]
	for run in re.findall('[\\u4e00-\\u9fff]+',term):
		if len(run)==1:grams.append(run);continue
		for i in range(len(run)-1):grams.append(run[i:i+2])
	return grams
@dataclass
class Fact:
	id:str;text:str;source:str='';scope:str=SCOPE_PRIVATE;tags:list[str]=field(default_factory=list);created_at:float=.0;shared_by:str='';shared_at:float=.0
	def __post_init__(self)->None:
		if not self.created_at:self.created_at=time.time()
		if self.scope not in(SCOPE_PRIVATE,SCOPE_SHARED):self.scope=SCOPE_PRIVATE
	def to_dict(self)->dict[str,Any]:
		out:dict[str,Any]={'id':self.id,'text':self.text,'source':self.source,'scope':self.scope,'tags':list(self.tags),'created_at':self.created_at}
		if self.shared_by:out['shared_by']=self.shared_by
		if self.shared_at:out['shared_at']=self.shared_at
		return out
	@classmethod
	def from_dict(cls,raw:dict[str,Any])->'Fact':
		try:created=float(raw.get('created_at')or 0)
		except(TypeError,ValueError):created=.0
		try:shared_at=float(raw.get('shared_at')or 0)
		except(TypeError,ValueError):shared_at=.0
		tags=raw.get('tags');return cls(id=str(raw.get('id')or''),text=str(raw.get('text')or''),source=str(raw.get('source')or''),scope=str(raw.get('scope')or SCOPE_PRIVATE),tags=[str(t)for t in tags]if isinstance(tags,list)else[],created_at=created,shared_by=str(raw.get('shared_by')or''),shared_at=shared_at)
class MemoryStore:
	def __init__(self,path:str|Path|None=None,*,persist:bool=True,audit:Optional[AuditLog]=None,bot_id:str='tangram')->None:self.path=Path(path)if path is not None else default_memory_path();self.persist=persist;self.audit=audit;self.bot_id=bot_id or'tangram';self._lock=threading.RLock();self._loaded=False;self._seq=0;self._learn=True;self._remember=True;(self._facts):list[Fact]=[];(self._sessions):dict[str,dict[str,Any]]={}
	@property
	def learn(self)->bool:
		with self._lock:self._ensure_loaded_locked();return self._learn
	@property
	def remember(self)->bool:
		with self._lock:self._ensure_loaded_locked();return self._remember
	def set_learn(self,value:bool)->None:
		with self._lock:self._ensure_loaded_locked();self._learn=bool(value);self._save_locked()
	def set_remember(self,value:bool)->None:
		with self._lock:self._ensure_loaded_locked();self._remember=bool(value);self._save_locked()
	def _ensure_loaded_locked(self)->None:
		if self._loaded:return
		self._loaded=True
		if not self.persist or not self.path.is_file():return
		try:raw=json.loads(self.path.read_text(encoding='utf-8'))
		except(OSError,UnicodeDecodeError,ValueError)as exc:print(f"[memory] 记忆文件损坏，已从空态开始：{exc}",file=sys.stderr,flush=True);return
		if not isinstance(raw,dict):return
		if isinstance(raw.get('learn'),bool):self._learn=raw['learn']
		if isinstance(raw.get('remember'),bool):self._remember=raw['remember']
		facts=raw.get('facts')
		if isinstance(facts,list):
			for item in facts:
				if not isinstance(item,dict):continue
				try:fact=Fact.from_dict(item)
				except Exception:continue
				if fact.id and fact.text:self._facts.append(fact)
		sessions=raw.get('sessions')
		if isinstance(sessions,dict):
			for(key,value)in sessions.items():
				if not isinstance(value,dict):continue
				points=value.get('points')
				if not isinstance(points,list):continue
				self._sessions[str(key)]={'points':[str(p)for p in points][:_MAX_POINTS_PER_SESSION],'turns':int(value.get('turns')or 0),'updated_at':float(value.get('updated_at')or 0)}
	def _save_locked(self,durable:bool=True)->bool:
		if not self.persist:return True
		doc={'version':1,'learn':self._learn,'remember':self._remember,'facts':[f.to_dict()for f in self._facts],'sessions':self._sessions,'updated_at':time.time()};tmp=self.path.with_name(self.path.name+'.tmp')
		try:
			self.path.parent.mkdir(parents=True,exist_ok=True);fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,384)
			try:
				with os.fdopen(fd,'w',encoding='utf-8')as fh:
					fh.write(json.dumps(doc,ensure_ascii=False));fh.flush()
					if durable:os.fsync(fh.fileno())
			except Exception:
				try:tmp.unlink(missing_ok=True)
				except OSError:pass
				raise
			os.replace(tmp,self.path)
			try:os.chmod(self.path,384)
			except OSError:pass
			return True
		except Exception as exc:
			try:tmp.unlink(missing_ok=True)
			except OSError:pass
			print(f"[memory] 写盘失败（已忽略）：{exc}",file=sys.stderr,flush=True);return False
	def learn_turn(self,session_key:str,role:str,text:str)->bool:
		key=(session_key or'default').strip()or'default';point_src=(text or'').strip()
		if not point_src:return False
		with self._lock:
			self._ensure_loaded_locked()
			if not self._learn:return False
			point=point_src.replace('\n',' ').strip()
			if len(point)>_MAX_POINT_CHARS:point=point[:_MAX_POINT_CHARS]+'…'
			point=f"{role or'user'}: {point}";session=self._sessions.setdefault(key,{'points':[],'turns':0,'updated_at':.0});points=session['points']
			if points and points[-1]==point:return False
			points.append(point);del points[:max(0,len(points)-_MAX_POINTS_PER_SESSION)];session['turns']=int(session.get('turns')or 0)+1;session['updated_at']=time.time();self._save_locked(durable=False);return True
	def session_summary(self,session_key:str)->list[str]:
		key=(session_key or'default').strip()or'default'
		with self._lock:
			self._ensure_loaded_locked();session=self._sessions.get(key)
			if not session:return[]
			return list(session.get('points')or[])
	def clear_session(self,session_key:str)->bool:
		key=(session_key or'default').strip()or'default'
		with self._lock:
			self._ensure_loaded_locked()
			if key not in self._sessions:return False
			del self._sessions[key];self._save_locked();return True
	def _next_id_locked(self)->str:self._seq+=1;return f"fact-{time.time_ns()}-{self._seq}"
	def save_fact(self,text:str,*,source:str='',tags:Optional[list[str]]=None,scope:str=SCOPE_PRIVATE,shared:bool=False,bot_id:str='')->dict[str,Any]:
		content=(text or'').strip()
		with self._lock:
			self._ensure_loaded_locked()
			if not self._remember:self._audit_locked('fact_save_rejected','denied','remember-off');return{'ok':False,'fact':None,'reason':'remember-off'}
			if not content:return{'ok':False,'fact':None,'reason':'empty'}
			if len(content)>_MAX_FACT_CHARS:return{'ok':False,'fact':None,'reason':'too-long'}
			if contains_secret(content):self._audit_locked('fact_save_rejected','denied','secret-rejected');return{'ok':False,'fact':None,'reason':'secret-rejected'}
			if len(self._facts)>=_MAX_FACTS:return{'ok':False,'fact':None,'reason':'fact-store-full'}
			final_scope=SCOPE_SHARED if shared or scope==SCOPE_SHARED else SCOPE_PRIVATE;fact=Fact(id=self._next_id_locked(),text=content,source=(source or'').strip(),scope=final_scope,tags=[str(t).strip()for t in tags or[]if str(t).strip()],shared_by=bot_id or self.bot_id if final_scope==SCOPE_SHARED else'',shared_at=time.time()if final_scope==SCOPE_SHARED else .0);self._facts.append(fact);self._save_locked();self._audit_locked('fact_save','info',f"id={fact.id} scope={fact.scope} source={fact.source or'-'}");return{'ok':True,'fact':fact,'reason':'ok'}
	def get_fact(self,fact_id:str)->Optional[Fact]:
		with self._lock:
			self._ensure_loaded_locked()
			for fact in self._facts:
				if fact.id==fact_id:return fact
			return None
	def list_facts(self,*,source:Optional[str]=None,tags:Optional[list[str]]=None,scope:Optional[str]=None,include_shared:bool=True)->list[Fact]:
		with self._lock:
			self._ensure_loaded_locked();out:list[Fact]=[];wanted_tags={str(t)for t in tags or[]if str(t)}
			for fact in self._facts:
				if not include_shared and fact.scope==SCOPE_SHARED:continue
				if scope is not None and fact.scope!=scope:continue
				if source is not None and fact.source!=source:continue
				if wanted_tags and not wanted_tags.intersection(fact.tags):continue
				out.append(fact)
			return out
	def search_facts(self,query:str)->list[Fact]:
		q=(query or'').strip()
		if not q:return[]
		lowered=q.lower()
		with self._lock:
			self._ensure_loaded_locked();by_id=[f for f in self._facts if q==f.id]
			if by_id:return by_id
			terms=_query_terms(lowered);scored:list[tuple[float,float,Fact]]=[]
			for f in self._facts:
				text=f.text.lower();score=.0
				if lowered in text:score+=1e2
				for term in terms:
					if term in text:score+=2.+min(len(term),8)/4.;continue
					hit=sum(1 for g in _cjk_grams(term)if g in text)
					if hit:score+=hit/max(len(term),1)
				if score>0:scored.append((score,f.created_at,f))
			scored.sort(key=lambda row:(row[0],row[1]),reverse=True);return[row[2]for row in scored]
	def forget_fact(self,query:str)->dict[str,Any]:
		q=(query or'').strip()
		if not q:return{'ok':False,'deleted':0,'ids':[]}
		with self._lock:
			self._ensure_loaded_locked();doomed:list[Fact]=[];exact=self.get_fact(q)
			if exact is not None:doomed=[exact]
			else:lowered=q.lower();doomed=[f for f in self._facts if lowered in f.text.lower()]
			if not doomed:return{'ok':False,'deleted':0,'ids':[]}
			ids={f.id for f in doomed};self._facts=[f for f in self._facts if f.id not in ids];self._save_locked();self._audit_locked('fact_forget','info',f"deleted={len(doomed)} ids={','.join(sorted(ids))}");return{'ok':True,'deleted':len(doomed),'ids':sorted(ids)}
	def _audit_locked(self,action:str,decision:str,detail:str)->None:
		if self.audit is None:return
		safe_append(self.audit,category='memory',action=action,decision=decision,actor=self.bot_id,detail=detail)
	def stats(self)->dict[str,Any]:
		with self._lock:self._ensure_loaded_locked();return{'facts':len(self._facts),'shared_facts':sum(1 for f in self._facts if f.scope==SCOPE_SHARED),'sessions':len(self._sessions),'points':sum(len(s.get('points')or[])for s in self._sessions.values()),'learn':self._learn,'remember':self._remember,'path':str(self.path)}
