from __future__ import annotations;import hashlib;import json;import math;import os;import re;import threading;import time;from dataclasses import asdict,dataclass,field;from pathlib import Path;from typing import Iterable;__all__=['MemoryEntry','MemoryFacet','MemoryStore']
@dataclass
class MemoryEntry:
	id:str;role:str;text:str;session_id:str='default';ts:float=.0
	def __post_init__(self)->None:
		if not self.ts:self.ts=time.time()
_SECRET=re.compile('(?i)(sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|Bearer\\s+[A-Za-z0-9._-]{16,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)');_DIM_HINTS=('我叫什么|我的名字|名字是|谁',('person.display_name',)),('说话|语气|风格|偏好|口吻|别客套',('preference.tone',)),('习惯|流程|平时怎么',('habit.workflow',)),('决定|架构|方案定',('decision.architecture',)),('项目|在做什么|最近弄',('project.active',))
@dataclass
class MemoryFacet:key:str;value:str;status:str='active';confidence:float=.9;source:str='user';evidence:str='';ts:float=field(default_factory=time.time);updated_ts:float=.0
def _grams(text:str)->list[str]:
	s=''.join(ch for ch in text if not ch.isspace());out:list[str]=[]
	for(i,ch)in enumerate(s):
		out.append(ch)
		if i+1<len(s):out.append(s[i:i+2])
	return out
def _vector(text:str)->dict[str,float]:
	tf:dict[str,float]={}
	for g in _grams(text):tf[g]=tf.get(g,.0)+1.
	norm=math.sqrt(sum(v*v for v in tf.values()))
	if norm:
		for k in tf:tf[k]/=norm
	return tf
def _cosine(a:dict[str,float],b:dict[str,float])->float:
	if not a or not b:return .0
	if len(a)>len(b):a,b=b,a
	return sum(v*b.get(k,.0)for(k,v)in a.items())
class MemoryStore:
	def __init__(self,data_dir:str|Path)->None:self.data_dir=Path(data_dir);self.data_dir.mkdir(parents=True,exist_ok=True);self.turns_path=self.data_dir/'memory_turns.jsonl';self.core_path=self.data_dir/'core_memory.json';self.facets_path=self.data_dir/'memory_facets.json';self.events_path=self.data_dir/'memory_events.jsonl';self._lock=threading.Lock();(self._cache):list[MemoryEntry]=[];(self._cache_key):tuple[int,int,int]|None=None;self._cache_offset=0;(self._vector_cache):dict[str,dict[str,float]]={};(self._core_cache):tuple[float,int,list[dict]]|None=None;(self._facets):dict[str,MemoryFacet]={};self._facets_loaded=False
	@staticmethod
	def _parse_line(line:str)->MemoryEntry|None:
		try:d=json.loads(line);return MemoryEntry(id=str(d['id']),role=str(d['role']),text=str(d['text']),session_id=str(d.get('session_id','default')),ts=float(d.get('ts',0)))
		except(ValueError,KeyError,TypeError):return None
	def _refresh_turns_cache(self)->None:
		path=self.turns_path
		if not path.is_file():self._cache=[];self._cache_key=None;self._cache_offset=0;self._vector_cache={};return
		st=path.stat();key=st.st_ino,st.st_mtime_ns,st.st_size
		if self._cache_key==key:return
		if self._cache_key is not None and self._cache_key[0]==st.st_ino and st.st_size>=self._cache_offset:
			with path.open('rb')as fh:
				fh.seek(self._cache_offset)
				while True:
					line=fh.readline()
					if not line:break
					new_offset=fh.tell();entry=self._parse_line(line.decode('utf-8',errors='replace').strip())
					if entry is not None:self._cache.append(entry);self._vector_cache.setdefault(entry.id,_vector(entry.text))
					self._cache_offset=new_offset
			self._cache_key=key;return
		text=path.read_text(encoding='utf-8');self._cache=[];self._vector_cache={}
		for line in text.splitlines():
			entry=self._parse_line(line)
			if entry is not None:self._cache.append(entry);self._vector_cache[entry.id]=_vector(entry.text)
		self._cache_key=key;self._cache_offset=st.st_size
	def add_turn(self,role:str,text:str,session_id:str='default')->MemoryEntry:
		if not text:raise ValueError('记忆文本不能为空')
		digest=hashlib.sha256(f"{time.time_ns()}{role}{text}{session_id}".encode('utf-8')).hexdigest()[:16];entry=MemoryEntry(id=digest,role=role,text=text,session_id=session_id,ts=time.time())
		with self._lock,self.turns_path.open('a',encoding='utf-8')as fh:fh.write(json.dumps(asdict(entry),ensure_ascii=False)+'\n');fh.flush()
		with self._lock:self._cache.append(entry);self._vector_cache[entry.id]=_vector(entry.text);st=self.turns_path.stat();self._cache_key=st.st_ino,st.st_mtime_ns,st.st_size;self._cache_offset=st.st_size
		return entry
	def load_turns(self,session_id:str|None=None,limit:int=200)->list[MemoryEntry]:
		with self._lock:
			self._refresh_turns_cache()
			if session_id is None:out=list(self._cache)
			else:out=[e for e in self._cache if e.session_id==session_id]
		return out[-limit:]
	def recent(self,session_id:str='default',k:int=8)->list[MemoryEntry]:return self.load_turns(session_id=session_id,limit=max(k*4,16))[-k:]
	def nearest_neighbors(self,query:str,k:int=4)->list[tuple[MemoryEntry,float]]:
		qv=_vector(query)
		with self._lock:self._refresh_turns_cache();entries=list(self._cache)
		scored:list[tuple[MemoryEntry,float]]=[]
		for e in entries:
			ev=self._vector_cache.get(e.id)
			if ev is None:ev=_vector(e.text);self._vector_cache[e.id]=ev
			s=_cosine(qv,ev)
			if s>0:age_h=max(.0,(time.time()-e.ts)/36e2);scored.append((e,s/(1.+age_h/72e1)))
		scored.sort(key=lambda p:(-p[1],p[0].ts));return scored[:max(1,k)]
	def _load_facets(self)->dict[str,MemoryFacet]:
		if self._facets_loaded:return self._facets
		self._facets_loaded=True
		if not self.facets_path.is_file():return self._facets
		try:
			data=json.loads(self.facets_path.read_text(encoding='utf-8'))
			for row in data.get('facets',[]):f=MemoryFacet(**{k:v for(k,v)in row.items()if k in MemoryFacet.__dataclass_fields__});self._facets[f.key]=f
		except(ValueError,OSError,TypeError):self._facets={}
		return self._facets
	def _save_facets(self)->None:rows=[asdict(f)for f in self._facets.values()];tmp=self.facets_path.with_suffix('.json.tmp');tmp.write_text(json.dumps({'schema_version':'1.0.0','facets':rows},ensure_ascii=False,indent=2),encoding='utf-8');os.replace(tmp,self.facets_path)
	def _event(self,action:str,key:str,extra:dict|None=None)->None:
		row={'action':action,'key':key,'ts':time.time()}
		if extra:row.update(extra)
		with self.events_path.open('a',encoding='utf-8')as fh:fh.write(json.dumps(row,ensure_ascii=False)+'\n')
	@staticmethod
	def _check_value(value:str)->None:
		if _SECRET.search(value):raise ValueError('包含密钥/令牌类信息，拒绝写入长期记忆')
	def facet_upsert(self,key:str,value:str,*,source:str='user',evidence:str='',confidence:float=.9)->MemoryFacet:
		key=str(key).strip().lower();value=str(value).strip()
		if not key or not value:raise ValueError('维度键与内容不能为空')
		self._check_value(value)
		with self._lock:facets=self._load_facets();old=facets.get(key);now=time.time();f=MemoryFacet(key=key,value=value,status='active',confidence=confidence,source=str(source),evidence=str(evidence),ts=old.ts if old else now,updated_ts=now);facets[key]=f;self._save_facets();self._event('upsert',key,{'value':value[:120]});return f
	def facet_propose(self,key:str,value:str,*,evidence:str='')->MemoryFacet:
		f=self.facet_upsert(key,value,source='assistant',evidence=evidence,confidence=.5)
		with self._lock:f.status='proposed';self._save_facets();self._event('propose',f.key)
		return f
	def facet_approve(self,key:str)->bool:
		key=str(key).strip().lower()
		with self._lock:
			facets=self._load_facets();f=facets.get(key)
			if not f or f.status!='proposed':return False
			f.status='active';f.confidence=.95;f.updated_ts=time.time();self._save_facets();self._event('approve',key);return True
	def facet_forget(self,key:str)->bool:
		key=str(key).strip().lower()
		with self._lock:
			facets=self._load_facets();f=facets.get(key)
			if not f or f.status=='forgotten':return False
			f.status='forgotten';f.updated_ts=time.time();self._save_facets();self._event('forget',key);return True
	def list_facets(self)->list[dict]:
		with self._lock:return[asdict(f)for f in self._load_facets().values()if f.status!='forgotten']
	def _facet_query_keys(self,query:str)->set[str]:
		keys:set[str]=set()
		for(pattern,dims)in _DIM_HINTS:
			if re.search(pattern,query):keys.update(dims)
		return keys
	def facet_recall(self,query:str,k:int=2)->list[tuple[MemoryFacet,float]]:
		with self._lock:active=[f for f in self._load_facets().values()if f.status=='active']
		wanted=self._facet_query_keys(query);qv=_vector(query);scored:list[tuple[MemoryFacet,float]]=[]
		for f in active:
			s=_cosine(qv,_vector(f.key+' '+f.value))
			if f.key in wanted:s+=.6
			s*=f.confidence
			if s>=.08:scored.append((f,round(s,4)))
		scored.sort(key=lambda p:(-p[1],p[0].key));return scored[:max(1,k)]
	def recall_text(self,query:str,k:int=4)->str:
		facets=[f for(f,_s)in self.facet_recall(query,k=2)];lines=[f"- [{f.key}] {f.value}"for f in facets]
		for(e,_s)in self.nearest_neighbors(query,max(1,k-len(lines))):lines.append(f"- {e.role}: {e.text[:120]}")
		return'\n'.join(lines)
	def list_core(self)->list[tuple[str,str]]:data=self._read_core();return[(str(r.get('id','')),str(r.get('text','')))for r in data]
	def core_commit(self,text:str)->str:
		if not text.strip():raise ValueError('核心记忆文本不能为空')
		with self._lock:rows=self._read_core();cid=hashlib.sha256(f"{time.time_ns()}{text}".encode('utf-8')).hexdigest()[:16];rows.append({'id':cid,'text':text.strip(),'ts':time.time()});self._write_core(rows)
		return cid
	def core_remove(self,cid:str)->bool:
		with self._lock:
			rows=self._read_core();kept=[r for r in rows if r.get('id')!=cid]
			if len(kept)==len(rows):return False
			self._write_core(kept);return True
	def clear(self)->None:
		with self._lock:self.turns_path.unlink(missing_ok=True);self.core_path.unlink(missing_ok=True);self._cache=[];self._cache_key=None;self._cache_offset=0;self._vector_cache={};self._core_cache=None;self.facets_path.unlink(missing_ok=True);self.events_path.unlink(missing_ok=True);self._facets={};self._facets_loaded=False
	def stats(self)->dict:
		with self._lock:self._refresh_turns_cache();turns=len(self._cache);core=len(self._read_core());facets=len(self._load_facets());events=len(self.events_path.read_text(encoding='utf-8').splitlines())if self.events_path.is_file()else 0;turns_bytes=self.turns_path.stat().st_size if self.turns_path.is_file()else 0
		return{'data_dir':str(self.data_dir.resolve()),'turns':turns,'core':core,'facets':facets,'events':events,'turns_bytes':turns_bytes}
	def _read_core(self)->list[dict]:
		if not self.core_path.is_file():return[]
		try:
			st=self.core_path.stat();cached=self._core_cache
			if cached and cached[0]==st.st_mtime and cached[1]==st.st_size:return cached[2]
			data=json.loads(self.core_path.read_text(encoding='utf-8'));notes=data.get('notes',[])if isinstance(data,dict)else[];self._core_cache=st.st_mtime,st.st_size,notes;return notes
		except(ValueError,OSError):return[]
	def _write_core(self,rows:Iterable[dict])->None:tmp=self.core_path.with_suffix('.json.tmp');tmp.write_text(json.dumps({'schema_version':'1.0.0','notes':list(rows)},ensure_ascii=False,indent=2),encoding='utf-8');os.replace(tmp,self.core_path);self._core_cache=None
