from __future__ import annotations;import subprocess;import threading;import time;import uuid;from dataclasses import dataclass,field;from enum import Enum;from pathlib import Path;from typing import Any,Callable,Optional;__all__=['SandboxProviderKind','SandboxExecResult','SandboxFileEntry','SandboxProvider','LocalSandboxProvider','SandboxProviderRegistry','SandboxTakeoverLease','SandboxTakeoverLeaseStatus','SandboxTakeover','get_takeover'];DEFAULT_LEASE_SECONDS=600;MAX_LEASE_SECONDS=600
class SandboxProviderKind(str,Enum):PROOT='proot';LOCAL='local'
@dataclass
class SandboxExecResult:
	ok:bool;kind:SandboxProviderKind;stdout:str='';stderr:str='';exit_code:int=-1;timed_out:bool=False;truncated:bool=False;status:str='ok';error:str='';cwd:str='.'
	@classmethod
	def takeover_refused(cls,kind:SandboxProviderKind,detail:str)->'SandboxExecResult':return cls(ok=False,kind=kind,status='takeover-active',error=f"沙箱正被人工接管，自动执行已暂停：{detail}")
	@classmethod
	def not_installed(cls,kind:SandboxProviderKind,detail:str)->'SandboxExecResult':return cls(ok=False,kind=kind,status='not-installed',error=detail)
	def to_dict(self)->dict[str,Any]:
		out:dict[str,Any]={'ok':self.ok,'kind':self.kind.value,'status':self.status,'stdout':self.stdout,'stderr':self.stderr,'exit_code':self.exit_code,'timed_out':self.timed_out,'truncated':self.truncated,'cwd':self.cwd}
		if self.error:out['error']=self.error
		return out
@dataclass
class SandboxFileEntry:
	name:str;path:str;is_directory:bool;size:int=0
	def to_dict(self)->dict[str,Any]:return{'name':self.name,'path':self.path,'is_directory':self.is_directory,'size':self.size}
class SandboxProvider:
	kind:SandboxProviderKind=SandboxProviderKind.LOCAL
	def __init__(self,takeover:Optional['SandboxTakeover']=None)->None:self.takeover=takeover
	@property
	def name(self)->str:return f"沙箱后端（{self.kind.value}）"
	def start(self)->dict[str,Any]:raise NotImplementedError
	def stop(self)->dict[str,Any]:raise NotImplementedError
	def status(self)->dict[str,Any]:raise NotImplementedError
	def exec(self,command:str,cwd:str='.',timeout:float=6e1,max_output_chars:int=65536)->SandboxExecResult:raise NotImplementedError
	def read_file(self,guest_path:str,max_bytes:int=1024*1024)->dict[str,Any]:raise NotImplementedError
	def write_file(self,guest_path:str,content:str)->dict[str,Any]:raise NotImplementedError
	def list_dir(self,guest_path:str)->dict[str,Any]:raise NotImplementedError
	def session_state(self)->dict[str,Any]:raise NotImplementedError
	def self_check(self)->dict[str,Any]:raise NotImplementedError
	def takeover_refusal(self)->Optional[SandboxExecResult]:
		takeover=self.takeover
		if takeover is None:return None
		lease=takeover.active_lease()
		if lease is None:return None
		return SandboxExecResult.takeover_refused(self.kind,f"持有人 {lease.holder}，原因 {lease.reason}，租约 {lease.id}，剩余 {lease.remaining_seconds()}s")
	@staticmethod
	def cap_output(text:str,max_chars:int)->str:
		if max_chars<=0:return''
		if len(text)<=max_chars:return text
		return text[:max_chars]+f"\n…[输出已截断，共 {len(text)} 字符，上限 {max_chars}]"
	@staticmethod
	def resolve_guest_path(rootfs_path:str|Path,workspace_path:str|Path,guest_path:str)->Optional[str]:
		g=(guest_path or'').strip()
		if not g:return None
		segs:list[str]=[]
		for part in g.split('/'):
			if not part or part=='.':continue
			if part=='..':return None
			segs.append(part)
		if not segs:return None
		root=str(rootfs_path).rstrip('/');ws=str(workspace_path).rstrip('/')
		if segs[0]=='workspace':
			if len(segs)==1:return ws
			return ws+'/'+'/'.join(segs[1:])
		if g.startswith('/'):return root+'/'+'/'.join(segs)
		return root+'/root/'+'/'.join(segs)
	@staticmethod
	def resolve_workspace_path(workspace_path:str|Path,path:str)->Optional[str]:
		p=(path or'').strip()
		if not p:return None
		ws=str(workspace_path).rstrip('/');joined=p if p.startswith('/')else ws+'/'+p;segs:list[str]=[]
		for part in joined.split('/'):
			if not part or part=='.':continue
			if part=='..':
				if not segs:return None
				segs.pop();continue
			segs.append(part)
		resolved='/'+'/'.join(segs)
		if resolved!=ws and not resolved.startswith(ws+'/'):return None
		return resolved
class LocalSandboxProvider(SandboxProvider):
	kind=SandboxProviderKind.LOCAL
	def __init__(self,workspace:str|Path,takeover:Optional['SandboxTakeover']=None)->None:super().__init__(takeover);self.workspace=Path(workspace)
	@property
	def name(self)->str:return'本机沙箱（宿主 shell）'
	def start(self)->dict[str,Any]:
		try:self.workspace.mkdir(parents=True,exist_ok=True);return{'ok':True,'kind':self.kind.value,'workspace':str(self.workspace)}
		except OSError as exc:return{'ok':False,'kind':self.kind.value,'error':f"工作区不可用：{exc}"}
	def stop(self)->dict[str,Any]:return{'ok':True,'kind':self.kind.value,'note':'本机 shell 无常驻进程，无需停止。'}
	def status(self)->dict[str,Any]:
		check=self.self_check();out:dict[str,Any]={'ok':True,'kind':self.kind.value,'running':check['ok']is True,'workspace':str(self.workspace),'shell':'/bin/sh'}
		if check['ok']is not True:out['error']=check.get('error','')
		return out
	def exec(self,command:str,cwd:str='.',timeout:float=6e1,max_output_chars:int=65536)->SandboxExecResult:
		refused=self.takeover_refusal()
		if refused is not None:return refused
		import os
		if os.name=='nt':return SandboxExecResult(ok=False,kind=self.kind,status='error',error='本机沙箱 exec 仅支持 POSIX shell，Windows 请用远端沙箱。',cwd=cwd)
		try:self.workspace.mkdir(parents=True,exist_ok=True)
		except OSError as exc:return SandboxExecResult(ok=False,kind=self.kind,status='error',error=f"工作区不可用：{exc}",cwd=cwd)
		resolved=self.resolve_workspace_path(str(self.workspace),cwd)
		if resolved is None:return SandboxExecResult(ok=False,kind=self.kind,status='error',error=f"工作目录越出沙箱工作区：{cwd}",cwd=cwd)
		try:proc=subprocess.Popen(['/bin/sh','-c',command],cwd=resolved,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,errors='replace')
		except OSError as exc:return SandboxExecResult(ok=False,kind=self.kind,status='error',error=f"宿主 shell 无法启动：{exc}",cwd=cwd)
		try:stdout,stderr=proc.communicate(timeout=timeout);timed_out=False;exit_code=proc.returncode
		except subprocess.TimeoutExpired:proc.kill();stdout,stderr=proc.communicate();timed_out=True;exit_code=124
		truncated=len(stdout)>max_output_chars or len(stderr)>max_output_chars;return SandboxExecResult(ok=not timed_out and exit_code==0,kind=self.kind,stdout=self.cap_output(stdout,max_output_chars),stderr=self.cap_output(stderr,max_output_chars),exit_code=exit_code,timed_out=timed_out,truncated=truncated,status='timeout'if timed_out else'ok'if exit_code==0 else'error',error='命令超时 %ss 已强杀'%int(timeout)if timed_out else''if exit_code==0 else f"exit {exit_code}",cwd=cwd)
	def read_file(self,guest_path:str,max_bytes:int=1024*1024)->dict[str,Any]:
		path=self.resolve_workspace_path(str(self.workspace),guest_path)
		if path is None:return{'ok':False,'error':f"路径越出沙箱工作区：{guest_path}"}
		f=Path(path)
		try:
			if not f.is_file():return{'ok':False,'error':f"文件不存在：{guest_path}"}
			size=f.stat().st_size
			if size>max_bytes:return{'ok':False,'error':f"文件过大（{size} 字节，上限 {max_bytes}）：{guest_path}"}
			return{'ok':True,'path':guest_path,'size':size,'content':f.read_text(encoding='utf-8')}
		except OSError as exc:return{'ok':False,'error':f"读取失败：{exc}"}
	def write_file(self,guest_path:str,content:str)->dict[str,Any]:
		path=self.resolve_workspace_path(str(self.workspace),guest_path)
		if path is None:return{'ok':False,'error':f"路径越出沙箱工作区：{guest_path}"}
		try:f=Path(path);f.parent.mkdir(parents=True,exist_ok=True);f.write_text(content,encoding='utf-8');return{'ok':True,'path':guest_path,'size':len(content)}
		except OSError as exc:return{'ok':False,'error':f"写入失败：{exc}"}
	def list_dir(self,guest_path:str)->dict[str,Any]:
		path=self.resolve_workspace_path(str(self.workspace),guest_path)
		if path is None:return{'ok':False,'error':f"路径越出沙箱工作区：{guest_path}"}
		d=Path(path)
		try:
			if not d.is_dir():return{'ok':False,'error':f"目录不存在：{guest_path}"}
			entries:list[SandboxFileEntry]=[]
			for child in sorted(d.iterdir(),key=lambda c:c.name):
				size=0
				if child.is_file():
					try:size=child.stat().st_size
					except OSError:size=0
				entries.append(SandboxFileEntry(name=child.name,path=f"{guest_path.rstrip('/')}/{child.name}",is_directory=child.is_dir(),size=size))
			return{'ok':True,'path':guest_path,'entries':[e.to_dict()for e in entries]}
		except OSError as exc:return{'ok':False,'error':f"列目录失败：{exc}"}
	def session_state(self)->dict[str,Any]:return{'kind':self.kind.value,'running':True,'workspace':str(self.workspace),'note':'本机沙箱无独立屏幕会话；会话状态即宿主终端状态。'}
	def self_check(self)->dict[str,Any]:
		import os
		if os.name=='nt':return{'ok':False,'kind':self.kind.value,'error':'本机沙箱 exec 仅支持 POSIX shell。'}
		shell_ok=Path('/bin/sh').exists();ws_ok=self.workspace.is_dir()or self.workspace.parent.is_dir();out:dict[str,Any]={'ok':shell_ok and ws_ok,'kind':self.kind.value,'shell':shell_ok,'workspace':ws_ok}
		if not shell_ok:out['error']='宿主 /bin/sh 不存在'
		elif not ws_ok:out['error']=f"工作区不存在且无法创建：{self.workspace}"
		return out
class SandboxTakeoverLeaseStatus(str,Enum):REQUESTED='requested';GRANTED='granted';RELEASED='released';EXPIRED='expired'
@dataclass
class SandboxTakeoverLease:
	id:str;holder:str;reason:str;requested_at:float;duration:float;granted_at:Optional[float]=None;status:SandboxTakeoverLeaseStatus=SandboxTakeoverLeaseStatus.REQUESTED;released_reason:str=''
	@property
	def expires_at(self)->float:return(self.granted_at if self.granted_at is not None else self.requested_at)+self.duration
	def is_expired_at(self,now:float)->bool:return self.status==SandboxTakeoverLeaseStatus.GRANTED and now>=self.expires_at
	def remaining_seconds(self,now:Optional[float]=None)->int:
		if self.status!=SandboxTakeoverLeaseStatus.GRANTED:return 0
		now=time.time()if now is None else now;return max(0,int(self.expires_at-now))
	def to_dict(self)->dict[str,Any]:
		out:dict[str,Any]={'id':self.id,'holder':self.holder,'reason':self.reason,'status':self.status.value,'requested_at':self.requested_at,'expires_at':self.expires_at}
		if self.granted_at is not None:out['granted_at']=self.granted_at
		if self.released_reason:out['released_reason']=self.released_reason
		return out
class SandboxTakeover:
	def __init__(self,on_audit:Optional[Callable[[str,dict[str,Any]],None]]=None,time_fn:Optional[Callable[[],float]]=None)->None:self.on_audit=on_audit;self._time_fn=time_fn or time.time;self._lock=threading.Lock();(self._lease):Optional[SandboxTakeoverLease]=None;self._seq=0
	def _now(self)->float:return self._time_fn()
	def active_lease(self)->Optional[SandboxTakeoverLease]:
		with self._lock:
			self._sweep_expired_locked();lease=self._lease
			if lease is not None and lease.status==SandboxTakeoverLeaseStatus.GRANTED:return lease
			return None
	def is_active(self)->bool:return self.active_lease()is not None
	def request(self,holder:str,reason:str,duration:Optional[float]=None)->dict[str,Any]:
		with self._lock:
			self._sweep_expired_locked();existing=self._lease
			if existing is not None and existing.status in(SandboxTakeoverLeaseStatus.REQUESTED,SandboxTakeoverLeaseStatus.GRANTED):return{'ok':False,'status':'already-active','error':'已有接管租约生效或待授权，不能重复申请','lease':existing.to_dict()}
			seconds=DEFAULT_LEASE_SECONDS if duration is None else float(duration)
			if seconds>MAX_LEASE_SECONDS:seconds=float(MAX_LEASE_SECONDS)
			if seconds<=0:seconds=float(DEFAULT_LEASE_SECONDS)
			self._seq+=1;lease=SandboxTakeoverLease(id=f"takeover-{time.time_ns()}-{self._seq}",holder=holder,reason=reason,requested_at=self._now(),duration=seconds);self._lease=lease;self._audit_locked('takeover.request',lease,{'requested_seconds':int(seconds)});return{'ok':True,'status':'requested','lease':lease.to_dict()}
	def grant(self,lease_id:str,by:str='human')->dict[str,Any]:
		with self._lock:
			self._sweep_expired_locked();lease=self._lease
			if lease is None or lease.id!=lease_id:return{'ok':False,'status':'not-found','error':f"接管租约不存在：{lease_id}"}
			if lease.status!=SandboxTakeoverLeaseStatus.REQUESTED:return{'ok':False,'status':'wrong-state','error':f"租约当前状态为 {lease.status.value}，不能授权",'lease':lease.to_dict()}
			lease.status=SandboxTakeoverLeaseStatus.GRANTED;lease.granted_at=self._now();self._audit_locked('takeover.grant',lease,{'by':by});return{'ok':True,'status':'granted','lease':lease.to_dict()}
	def release(self,lease_id:str,by:str='human',reason:str='done')->dict[str,Any]:
		with self._lock:
			self._sweep_expired_locked();lease=self._lease
			if lease is None or lease.id!=lease_id:return{'ok':False,'status':'not-found','error':f"接管租约不存在：{lease_id}"}
			if lease.status not in(SandboxTakeoverLeaseStatus.REQUESTED,SandboxTakeoverLeaseStatus.GRANTED):return{'ok':False,'status':'wrong-state','error':f"租约当前状态为 {lease.status.value}，不能释放",'lease':lease.to_dict()}
			lease.status=SandboxTakeoverLeaseStatus.RELEASED;lease.released_reason=reason;self._audit_locked('takeover.release',lease,{'by':by,'released_reason':reason});return{'ok':True,'status':'released','lease':lease.to_dict()}
	def status(self)->dict[str,Any]:
		lease=self.active_lease();out:dict[str,Any]={'active':lease is not None,'max_lease_seconds':MAX_LEASE_SECONDS}
		if lease is not None:out['lease']=lease.to_dict();out['remaining_seconds']=lease.remaining_seconds(self._now())
		return out
	def _sweep_expired_locked(self)->None:
		lease=self._lease
		if lease is None:return
		if lease.status==SandboxTakeoverLeaseStatus.GRANTED and lease.is_expired_at(self._now()):lease.status=SandboxTakeoverLeaseStatus.EXPIRED;lease.released_reason='expired';self._audit_locked('takeover.expired',lease,{})
	def _audit_locked(self,action:str,lease:SandboxTakeoverLease,extra:dict[str,Any])->None:
		cb=self.on_audit
		if cb is None:return
		detail:dict[str,Any]={'lease':lease.id,'holder':lease.holder,'reason':lease.reason,'remaining_seconds':lease.remaining_seconds(self._now())};detail.update(extra)
		try:cb(action,detail)
		except Exception:pass
class SandboxProviderRegistry:
	def __init__(self,takeover:SandboxTakeover,default_kind:SandboxProviderKind=SandboxProviderKind.PROOT)->None:self.takeover=takeover;self.default_kind=default_kind;(self._factories):dict[SandboxProviderKind,Callable[[],SandboxProvider]]={};(self._current):Optional[SandboxProvider]=None;(self._current_kind):Optional[SandboxProviderKind]=None;(self.last_switch_error):Optional[str]=None;(self.last_fallback_reason):Optional[str]=None
	def register(self,kind:SandboxProviderKind,factory:Callable[[],SandboxProvider])->None:self._factories[kind]=factory
	@property
	def available_kinds(self)->list[str]:return[k.value for k in self._factories]
	@property
	def current(self)->SandboxProvider:
		if self._current is not None:return self._current
		return self._build(self.default_kind)
	@property
	def current_kind(self)->SandboxProviderKind:return self._current_kind or self.default_kind
	def _build(self,kind:SandboxProviderKind)->SandboxProvider:
		factory=self._factories.get(kind)
		if factory is None:raise ValueError(f"未注册的沙箱后端：{kind.value}")
		provider=factory();provider.takeover=self.takeover;self._current=provider;self._current_kind=kind;return provider
	def switch_to(self,kind:SandboxProviderKind)->dict[str,Any]:
		factory=self._factories.get(kind)
		if factory is None:self.last_switch_error=f"未注册的沙箱后端：{kind.value}";return{'ok':False,'error':self.last_switch_error}
		candidate=factory();candidate.takeover=self.takeover;check=candidate.self_check()
		if check.get('ok')is True:self._current=candidate;self._current_kind=kind;self.last_switch_error=None;self.last_fallback_reason=None;return{'ok':True,'kind':kind.value}
		reason=str(check.get('error')or'自检失败');self.last_switch_error=f"{kind.value} 自检失败：{reason}"
		if kind==self.default_kind:return{'ok':False,'error':self.last_switch_error,'kind':kind.value}
		fb_factory=self._factories.get(self.default_kind)
		if fb_factory is None:return{'ok':False,'error':self.last_switch_error,'kind':kind.value}
		fallback=fb_factory();fallback.takeover=self.takeover;fb_check=fallback.self_check()
		if fb_check.get('ok')is not True:return{'ok':False,'error':self.last_switch_error,'fallback_error':str(fb_check.get('error')or'自检失败'),'kind':kind.value}
		self._current=fallback;self._current_kind=self.default_kind;self.last_fallback_reason=self.last_switch_error;return{'ok':True,'kind':self.default_kind.value,'fallback':True,'reason':self.last_fallback_reason}
	def exec(self,command:str,cwd:str='.',timeout:float=6e1,max_output_chars:int=65536)->SandboxExecResult:return self.current.exec(command,cwd=cwd,timeout=timeout,max_output_chars=max_output_chars)
	def status(self)->dict[str,Any]:
		current_status=self.current.status();out:dict[str,Any]={'ok':True,'current_kind':self.current_kind.value,'available_kinds':self.available_kinds,'takeover_active':self.takeover.is_active(),'current':current_status}
		if self.last_switch_error is not None:out['last_switch_error']=self.last_switch_error
		if self.last_fallback_reason is not None:out['last_fallback_reason']=self.last_fallback_reason
		return out
_TAKEOVER:Optional[SandboxTakeover]=None;_TAKEOVER_LOCK=threading.Lock()
def get_takeover()->SandboxTakeover:
	global _TAKEOVER
	if _TAKEOVER is None:
		with _TAKEOVER_LOCK:
			if _TAKEOVER is None:_TAKEOVER=SandboxTakeover()
	return _TAKEOVER
