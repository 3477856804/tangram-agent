from __future__ import annotations;import json;import os;import re;import sys;import threading;import time;from pathlib import Path;from typing import Any,Optional;LEVEL_ASK='ask';LEVEL_AUTO='auto';LEVEL_DENY='deny';LEVELS=LEVEL_ASK,LEVEL_AUTO,LEVEL_DENY;DEFAULT_LEVEL=LEVEL_ASK;CATEGORY_OUTBOUND='outbound_send';CATEGORY_SANDBOX='sandbox_exec';CATEGORIES=CATEGORY_OUTBOUND,CATEGORY_SANDBOX;APPROVAL_TTL_S=600;_FORCED_DENY_COMMAND=re.compile('\\brm\\s+-(?:[a-zA-Z]*[rR][a-zA-Z]*[fF]|[a-zA-Z]*[fF][a-zA-Z]*[rR])|\\bmkfs\\b|\\bdd\\s+if=')
def _data_dir()->Path:return Path(os.environ.get('TANGRAM_DATA')or str(Path.home()/'.tangram'))
def default_policy_path()->Path:return _data_dir()/'approval_policy.json'
def default_pending_path()->Path:return _data_dir()/'approval_pending.json'
def _read_json(path:Path)->dict[str,Any]:
	try:
		if not path.is_file():return{}
		decoded=json.loads(path.read_text(encoding='utf-8'))
	except(OSError,ValueError,UnicodeDecodeError):return{}
	return decoded if isinstance(decoded,dict)else{}
def _write_json(path:Path,data:dict[str,Any])->bool:
	try:
		path.parent.mkdir(parents=True,exist_ok=True);tmp=path.with_suffix(path.suffix+'.tmp');tmp.write_text(json.dumps(data,ensure_ascii=False),encoding='utf-8');tmp.rename(path)
		try:os.chmod(path,384)
		except OSError:pass
		return True
	except Exception as exc:print(f"[approval] 写入失败（已忽略）：{exc}",file=sys.stderr,flush=True);return False
class ApprovalPolicy:
	def __init__(self,policy_path:str|Path|None=None,pending_path:str|Path|None=None)->None:self.policy_path=Path(policy_path)if policy_path is not None else default_policy_path();self.pending_path=Path(pending_path)if pending_path is not None else default_pending_path();self._lock=threading.Lock();self._seq=0;(self._levels):dict[str,dict[str,dict[str,Any]]]={};(self._pending):list[dict[str,Any]]=[];(self._approved):list[dict[str,Any]]=[];self._load_locked()
	def _load_locked(self)->None:
		raw=_read_json(self.policy_path);levels:dict[str,dict[str,dict[str,Any]]]={}
		for(category,entries)in(raw.get('levels')or{}).items():
			if not isinstance(entries,dict):continue
			for(key,item)in entries.items():
				if not isinstance(item,dict):continue
				level=str(item.get('level')or'')
				if level not in LEVELS:continue
				levels.setdefault(str(category),{})[str(key)]={'level':level,'set_by':str(item.get('set_by')or''),'set_at':float(item.get('set_at')or 0)}
		self._levels=levels;pending=_read_json(self.pending_path).get('pending')or[];self._pending=[p for p in pending if isinstance(p,dict)and p.get('id')]
	def _save_locked(self)->None:_write_json(self.policy_path,{'levels':self._levels});_write_json(self.pending_path,{'pending':self._pending})
	def decide(self,category:str,key:str='')->str:
		with self._lock:
			item=self._levels.get(str(category),{}).get(str(key))
			if item is None:item=self._levels.get(str(category),{}).get('')
			if item is None:return DEFAULT_LEVEL
			level=str(item.get('level')or'');return level if level in LEVELS else DEFAULT_LEVEL
	def decide_sandbox(self,command:str)->str:
		if _FORCED_DENY_COMMAND.search(str(command or'')):return LEVEL_DENY
		return self.decide(CATEGORY_SANDBOX,'')
	def set_level(self,category:str,key:str='',level:str=LEVEL_ASK,actor:str='user',confirmed:bool=False)->dict[str,Any]:
		category=str(category);key=str(key);level=str(level or'')
		if category not in CATEGORIES:return{'ok':False,'error':f"未知审批分类：{category}"}
		if level not in LEVELS:return{'ok':False,'error':f"未知审批级别：{level}"}
		if level==LEVEL_AUTO and not confirmed:return{'ok':False,'error':'设为 auto（不再询问）需要用户显式确认：confirmed=true'}
		with self._lock:self._levels.setdefault(category,{})[key]={'level':level,'set_by':str(actor or'user'),'set_at':time.time()};self._save_locked();return{'ok':True,'category':category,'key':key,'level':level}
	def get_policy(self)->dict[str,Any]:
		with self._lock:return{'ok':True,'levels':json.loads(json.dumps(self._levels))}
	@staticmethod
	def _expires_at_of(entry:dict[str,Any])->float:
		expires=float(entry.get('expires_at')or 0)
		if expires>0:return expires
		return float(entry.get('created_at')or 0)+APPROVAL_TTL_S
	def _prune_expired_locked(self)->bool:
		now=time.time();before=len(self._pending);self._pending=[p for p in self._pending if self._expires_at_of(p)>now]
		if len(self._pending)!=before:self._save_locked();return True
		return False
	def request_approval(self,category:str,key:str='',subject:str='',detail:str='',actor:str='system')->dict[str,Any]:
		from.audit import SecretRedactor
		with self._lock:
			self._prune_expired_locked();self._seq+=1;created=time.time();entry:dict[str,Any]={'id':f"appr-{time.time_ns()}-{self._seq}",'category':str(category),'key':str(key),'subject':str(subject),'detail':SecretRedactor.redact(str(detail or''))[:500],'actor':str(actor or'system'),'created_at':created,'expires_at':created+APPROVAL_TTL_S,'status':'pending'};self._pending.append(entry)
			if len(self._pending)>200:self._pending=self._pending[-200:]
			self._save_locked();return dict(entry)
	def list_pending(self)->list[dict[str,Any]]:
		with self._lock:self._prune_expired_locked();return[dict(p)for p in self._pending]
	def resolve_approval(self,approval_id:str,allow:bool,actor:str='user')->Optional[dict[str,Any]]:
		with self._lock:
			for(i,entry)in enumerate(self._pending):
				if entry.get('id')==approval_id:
					now=time.time()
					if self._expires_at_of(entry)<=now:resolved=dict(entry);resolved['status']='expired';resolved['expires_at']=self._expires_at_of(entry);resolved['resolved_by']='system';resolved['resolved_at']=now;del self._pending[i];self._prune_expired_locked();self._save_locked();return resolved
					resolved=dict(entry);resolved['status']='approved'if allow else'rejected';resolved['resolved_by']=str(actor or'user');resolved['resolved_at']=now;del self._pending[i]
					if allow:self._approved.append({'category':resolved['category'],'key':resolved['key'],'subject':resolved['subject'],'approved_at':resolved['resolved_at'],'expires_at':resolved['resolved_at']+APPROVAL_TTL_S})
					self._save_locked();return resolved
		return None
	def has_approval(self,category:str,key:str='',subject:str='')->bool:
		now=time.time()
		with self._lock:return any(t.get('category')==str(category)and t.get('key')==str(key)and t.get('subject')==str(subject)and float(t.get('expires_at')or 0)>now for t in self._approved)
	def consume_approval(self,category:str,key:str='',subject:str='')->bool:
		now=time.time()
		with self._lock:
			self._approved=[t for t in self._approved if float(t.get('expires_at')or 0)>now]
			for(i,token)in enumerate(self._approved):
				if token.get('category')==str(category)and token.get('key')==str(key)and token.get('subject')==str(subject):del self._approved[i];return True
		return False
