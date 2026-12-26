from __future__ import annotations;import base64;import hashlib;import hmac;import json;import os;import secrets;import stat;import threading;import time;from dataclasses import dataclass,field;from pathlib import Path;from typing import Optional;from..util import now_ts
@dataclass
class AccountSession:
	adapter:str;handle:str;encrypted_token:str='';scan_session:str='';connected:bool=False;last_seen:float=field(default_factory=now_ts)
	@property
	def key(self)->str:return f"{self.adapter}:{self.handle}"
class CredentialVault:
	_MAGIC=b'TANGRM1'
	def __init__(self,key_file:str)->None:self.key_file=key_file;(self._master):Optional[bytes]=None
	def _load_master(self)->bytes:
		if self._master is not None:return self._master
		if os.path.exists(self.key_file):
			with open(self.key_file,'rb')as fh:self._master=fh.read()
		else:
			self._master=secrets.token_bytes(32);fd=os.open(self.key_file,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,384)
			with os.fdopen(fd,'wb')as fh:fh.write(self._master)
			os.chmod(self.key_file,384)
		return self._master
	@staticmethod
	def _derive(salt:bytes,master:bytes)->bytes:return hashlib.pbkdf2_hmac('sha256',master,salt,iterations=100000)
	@staticmethod
	def _keystream(key:bytes,salt:bytes,length:int)->bytes:
		out=b'';block=0
		while len(out)<length:out+=hmac.new(key,salt+block.to_bytes(4,'big'),hashlib.sha256).digest();block+=1
		return out[:length]
	def encrypt(self,plaintext:str)->str:master=self._load_master();salt=secrets.token_bytes(16);key=self._derive(salt,master);data=plaintext.encode('utf-8');stream=self._keystream(key,salt,len(data));cipher=bytes(a^b for(a,b)in zip(data,stream));tag=hmac.new(key,salt+cipher,hashlib.sha256).digest();blob=self._MAGIC+salt+tag+cipher;return base64.b64encode(blob).decode('ascii')
	def decrypt(self,ciphertext:str)->str:
		master=self._load_master();blob=base64.b64decode(ciphertext.encode('ascii'))
		if not blob.startswith(self._MAGIC):raise ValueError('凭据格式非法')
		body=blob[len(self._MAGIC):];salt,rest=body[:16],body[16:];tag,cipher=rest[:32],rest[32:];key=self._derive(salt,master);expect=hmac.new(key,salt+cipher,hashlib.sha256).digest()
		if not hmac.compare_digest(tag,expect):raise ValueError('凭据完整性校验失败（可能被篡改）')
		stream=self._keystream(key,salt,len(cipher));data=bytes(a^b for(a,b)in zip(cipher,stream));return data.decode('utf-8')
class ScanSessionRegistry:
	def __init__(self,path:str|Path)->None:self.path=Path(path);self._lock=threading.Lock()
	def _read(self)->dict[str,dict]:
		if not self.path.is_file():return{}
		try:data=json.loads(self.path.read_text(encoding='utf-8'));return data.get('sessions',{})if isinstance(data,dict)else{}
		except(OSError,ValueError):return{}
	def _write(self,sessions:dict[str,dict])->None:
		self.path.parent.mkdir(parents=True,exist_ok=True);tmp=self.path.with_suffix('.json.tmp');tmp.write_text(json.dumps({'schema_version':'1.0.0','sessions':sessions},ensure_ascii=False,indent=2),encoding='utf-8');os.replace(tmp,self.path)
		try:os.chmod(self.path,384)
		except OSError:pass
	def begin(self,adapter:str,handle:str,ttl_s:float=3e2)->str:
		sid=secrets.token_urlsafe(24);now=time.time()
		with self._lock:sessions=self._read();sessions[sid]={'adapter':adapter,'handle':handle,'created_at':now,'expires_at':now+ttl_s,'state':'waiting'};self._write(sessions)
		return sid
	def poll(self,sid:str)->dict|None:
		with self._lock:
			sessions=self._read();rec=sessions.get(sid)
			if rec is None:return None
			if float(rec.get('expires_at',0))<=time.time():sessions.pop(sid,None);self._write(sessions);return None
			return dict(rec)
	def confirm(self,sid:str)->bool:
		with self._lock:
			sessions=self._read();rec=sessions.get(sid)
			if rec is None or float(rec.get('expires_at',0))<=time.time():return False
			rec['state']='confirmed';rec['confirmed_at']=time.time();self._write(sessions);return True
	def expire(self)->int:
		with self._lock:
			sessions=self._read();keep={k:v for(k,v)in sessions.items()if float(v.get('expires_at',0))>time.time()};removed=len(sessions)-len(keep)
			if removed:self._write(keep)
			return removed
class AccountPool:
	def __init__(self,key_file:str='im_account_key.bin')->None:(self._accounts):dict[str,AccountSession]={};self.vault=CredentialVault(key_file);(self.context_isolation):bool=True;self.scan_sessions=ScanSessionRegistry(Path(key_file).resolve().parent/'scan_sessions.json')
	def put(self,acc:AccountSession)->None:self._accounts[acc.key]=acc
	def get(self,adapter:str,handle:str)->Optional[AccountSession]:return self._accounts.get(f"{adapter}:{handle}")
	def status(self,adapter:str)->list[AccountSession]:return[a for(k,a)in self._accounts.items()if k.startswith(adapter+':')]
	def all_status(self)->list[AccountSession]:return list(self._accounts.values())
	def store_secret(self,adapter:str,handle:str,secret:str)->None:acc=self.get(adapter,handle)or AccountSession(adapter=adapter,handle=handle);acc.encrypted_token=self.vault.encrypt(secret);acc.last_seen=now_ts();self.put(acc)
	def load_secret(self,adapter:str,handle:str)->Optional[str]:
		acc=self.get(adapter,handle)
		if acc is None or not acc.encrypted_token:return None
		return self.vault.decrypt(acc.encrypted_token)
	def mark_connected(self,adapter:str,handle:str,connected:bool=True)->None:
		acc=self.get(adapter,handle)
		if acc is None:return
		acc.connected=connected;acc.last_seen=now_ts()
	def begin_scan(self,adapter:str,handle:str,ttl_s:float=3e2)->str:sid=self.scan_sessions.begin(adapter,handle,ttl_s=ttl_s);acc=self.get(adapter,handle)or AccountSession(adapter=adapter,handle=handle);acc.scan_session=sid;acc.last_seen=now_ts();self.put(acc);return sid
	def poll_scan(self,sid:str)->dict|None:return self.scan_sessions.poll(sid)
	def confirm_scan(self,sid:str)->bool:
		rec=self.scan_sessions.poll(sid)
		if rec is None or not self.scan_sessions.confirm(sid):return False
		self.mark_connected(str(rec['adapter']),str(rec['handle']),True);return True
	def contexts_isolated(self)->bool:return self.context_isolation
	def is_context_isolated(self,adapter:str,handle:str)->bool:
		if not self.context_isolation:return False
		acc=self.get(adapter,handle);return acc is not None
	def assert_secure_permissions(self)->bool:
		try:mode=stat.S_IMODE(os.stat(self.vault.key_file).st_mode)
		except OSError:return False
		return mode==384
	def rotate_master_key(self)->None:
		recovered:list[tuple[str,str,str]]=[]
		for acc in list(self._accounts.values()):
			if acc.encrypted_token:secret=self.vault.decrypt(acc.encrypted_token);recovered.append((acc.adapter,acc.handle,secret))
		self.vault._master=secrets.token_bytes(32);fd=os.open(self.vault.key_file,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,384)
		with os.fdopen(fd,'wb')as fh:fh.write(self.vault._master)
		os.chmod(self.vault.key_file,384)
		for(adapter,handle,secret)in recovered:self.store_secret(adapter,handle,secret)
		self.vault._master=None
