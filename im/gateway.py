from __future__ import annotations;import json;import os;import queue;import threading;from abc import ABC,abstractmethod;from dataclasses import dataclass,field;from pathlib import Path;from typing import Any,Callable,Optional;from.account.pool import AccountPool;from.approval import CATEGORY_OUTBOUND,LEVEL_ASK,LEVEL_AUTO,LEVEL_DENY,ApprovalPolicy;from.audit import AuditLog,safe_append;from.risk.guard import RiskGuard;from.util import now_ts
@dataclass
class MultimodalMessage:
	user_id:str;platform:str;modality:str;payload:Any;ts:float=field(default_factory=now_ts);message_id:str=''
	def __post_init__(self)->None:
		if not self.message_id:self.message_id=f"{self.platform}:{self.user_id}:{self.ts:.3f}"
def _platform_key(platform:str)->str:
	p=(platform or'').strip().lower()
	if p.startswith('wechat'):return'wechat'
	if p.startswith('qq'):return'qq'
	if p.startswith('feishu'):return'feishu'
	if p.startswith('telegram'):return'telegram'
	if p.startswith('whatsapp'):return'whatsapp'
	return p
class Adapter(ABC):
	name:str='base';enabled:bool=True
	@abstractmethod
	def connect(self,account:Any)->None:raise NotImplementedError
	@abstractmethod
	def parse_inbound(self,raw:dict[str,Any])->MultimodalMessage:raise NotImplementedError
	@abstractmethod
	def send_outbound(self,msg:MultimodalMessage)->None:raise NotImplementedError
	def start(self)->None:return None
	def stop(self)->None:return None
class AgentRuntimeHook:
	def __init__(self,inbox_path:str|Path|None=None)->None:
		(self.queue):'queue.Queue[MultimodalMessage]'=queue.Queue();(self.on_reply):Optional[Callable[[MultimodalMessage],None]]=None;(self.handler):Optional[Callable[[MultimodalMessage],Optional[str]]]=None;(self.reply):Optional[Callable[[MultimodalMessage,str],None]]=None
		if inbox_path is None:data_dir=os.environ.get('TANGRAM_DATA')or str(Path.home()/'.tangram');inbox_path=Path(data_dir)/'im_inbox.jsonl'
		self.inbox_path=Path(inbox_path);self._lock=threading.Lock();(self._thread):Optional[threading.Thread]=None;self._stop_event=threading.Event();self._processed=0;self._failed=0
	def _persist(self,msg:MultimodalMessage)->None:
		try:
			self.inbox_path.parent.mkdir(parents=True,exist_ok=True);record={'ts':msg.ts,'platform':msg.platform,'user_id':msg.user_id,'modality':msg.modality,'payload':msg.payload if isinstance(msg.payload,(str,int,float,dict,list))else str(msg.payload),'message_id':msg.message_id}
			with self._lock,self.inbox_path.open('a',encoding='utf-8')as fh:fh.write(json.dumps(record,ensure_ascii=False)+'\n');fh.flush()
		except OSError as exc:self._failed+=1;print(f"[gateway] inbox 落盘失败：{exc}",flush=True)
	def replay(self,limit:int=200)->list[dict]:
		if not self.inbox_path.is_file():return[]
		lines=self.inbox_path.read_text(encoding='utf-8').splitlines()[-limit:];out:list[dict]=[]
		for line in lines:
			try:out.append(json.loads(line))
			except ValueError:continue
		return out
	def set_handler(self,handler:Callable[[MultimodalMessage],Optional[str]],reply:Optional[Callable[[MultimodalMessage,str],None]]=None)->None:self.handler=handler;self.reply=reply
	def deliver(self,msg:MultimodalMessage)->None:
		self._persist(msg);self.queue.put(msg)
		if self.on_reply is not None:self.on_reply(msg)
		if self.handler is not None:self._process(msg)
	def _process(self,msg:MultimodalMessage)->None:
		try:answer=self.handler(msg)if self.handler else None
		except Exception as exc:self._failed+=1;print(f"[gateway] runtime handler 失败：{exc}",flush=True);return
		if answer and self.reply is not None:
			try:self.reply(msg,answer)
			except Exception as exc:self._failed+=1;print(f"[gateway] runtime reply 失败：{exc}",flush=True)
		self._processed+=1
	def pop(self,block:bool=True,timeout:Optional[float]=None)->Optional[MultimodalMessage]:
		try:return self.queue.get(block=block,timeout=timeout)
		except queue.Empty:return None
	def drain(self,handler:Callable[[MultimodalMessage],Optional[str]],max_items:int=1000)->int:
		done=0
		while done<max_items:
			msg=self.pop(block=False)
			if msg is None:break
			old=self.handler;self.handler=handler
			try:self._process(msg)
			finally:self.handler=old
			done+=1
		return done
	def start(self)->bool:
		if self.handler is None or self._thread is not None and self._thread.is_alive():return False
		self._stop_event.clear();self._thread=threading.Thread(target=self._run,daemon=True,name='agent-runtime');self._thread.start();return True
	def _run(self)->None:
		while not self._stop_event.is_set():
			msg=self.pop(block=True,timeout=.3)
			if msg is not None:self._process(msg)
	def stop(self)->None:
		self._stop_event.set()
		if self._thread is not None:self._thread.join(timeout=2.);self._thread=None
	def stats(self)->dict:return{'queued':self.queue.qsize(),'processed':self._processed,'failed':self._failed,'inbox':str(self.inbox_path.resolve()),'inbox_bytes':self.inbox_path.stat().st_size if self.inbox_path.is_file()else 0,'worker_alive':bool(self._thread and self._thread.is_alive())}
class Gateway:
	def __init__(self,agent_runtime:Optional[AgentRuntimeHook]=None,audit_log:Optional[AuditLog]=None,approval_policy:Optional[ApprovalPolicy]=None)->None:(self.adapters):dict[str,Adapter]={};(self.risk):RiskGuard=RiskGuard();(self.accounts):AccountPool=AccountPool();(self.agent_runtime):AgentRuntimeHook=agent_runtime or AgentRuntimeHook();(self.audit_log):AuditLog=audit_log if audit_log is not None else AuditLog();(self.approval_policy):ApprovalPolicy=approval_policy if approval_policy is not None else ApprovalPolicy();(self.running):bool=False;self._lock=threading.Lock();(self._inbound_count):int=0;(self._outbound_count):int=0;(self._blocked_count):int=0;(self._contexts):dict[str,list]={};(self._context_max):int=16
	def register(self,adapter:Adapter)->None:
		with self._lock:self.adapters[adapter.name]=adapter
	def unregister(self,name:str)->None:
		with self._lock:self.adapters.pop(name,None)
	def adapter(self,name:str)->Adapter:
		with self._lock:
			if name not in self.adapters:raise KeyError(f"未注册的 Adapter: {name}")
			return self.adapters[name]
	def set_adapter_enabled(self,name:str,enabled:bool)->None:
		with self._lock:
			adp=self.adapters.get(name)
			if adp is None:raise KeyError(f"未注册的 Adapter: {name}")
			adp.enabled=enabled
	def register_default_adapters(self)->None:from.adapters.qq_napcat import QQNapCatAdapter;from.adapters.qq_official import QQOfficialAdapter;from.adapters.wechat_ilink import WeChatILinkAdapter;from.adapters.wechat_official import WeChatOfficialAdapter;from.adapters.wechat_unofficial import WeChatUnofficialAdapter;self.register(WeChatOfficialAdapter());self.register(WeChatUnofficialAdapter());self.register(QQOfficialAdapter());self.register(QQNapCatAdapter());self.register(WeChatILinkAdapter())
	def start(self)->None:
		self.running=True;self.agent_runtime.start()
		for adp in self.adapters.values():
			try:adp.start()
			except Exception:continue
	def stop(self)->None:
		self.running=False;self.agent_runtime.stop()
		for adp in self.adapters.values():
			try:adp.stop()
			except Exception:continue
	def handle_inbound(self,raw:dict[str,Any],adapter_name:str)->MultimodalMessage:
		adp=self.adapter(adapter_name)
		if not adp.enabled:raise RuntimeError(f"Adapter 已禁用: {adapter_name}")
		msg=adp.parse_inbound(raw);self._record_context(msg)
		with self._lock:self._inbound_count+=1
		self.agent_runtime.deliver(msg);return msg
	def _record_context(self,msg:MultimodalMessage)->None:
		if not self.accounts.context_isolation:key='*'
		else:key=f"{msg.platform}:{msg.user_id}"
		buf=self._contexts.setdefault(key,[]);buf.append({'ts':msg.ts,'modality':msg.modality,'payload':msg.payload})
		if len(buf)>self._context_max:buf[:]=buf[-self._context_max:]
	def get_context(self,platform:str,user_id:str)->list:key=f"{platform}:{user_id}"if self.accounts.context_isolation else'*';return list(self._contexts.get(key,[]))
	def outbound_allowed(self,msg:MultimodalMessage)->tuple[bool,str]:
		with self._lock:adp=self.adapters.get(msg.platform)
		if adp is None:return False,f"unknown-adapter:{msg.platform}"
		if not adp.enabled:return False,f"adapter-disabled:{msg.platform}"
		key=_platform_key(msg.platform);level=self.approval_policy.decide(CATEGORY_OUTBOUND,key=key)
		if level==LEVEL_DENY:return False,f"approval-deny:{msg.platform}"
		if level==LEVEL_ASK and not self.approval_policy.has_approval(CATEGORY_OUTBOUND,key=key,subject=msg.user_id):return False,'needs-approval'
		if msg.user_id in self.risk.user_whitelist:return True,'whitelisted'
		return self.risk.pre_send(msg)
	def _audit_outbound(self,msg:MultimodalMessage,decision:str,reason:str)->None:safe_append(self.audit_log,category='im.outbound',action='send_outbound',decision=decision,actor=msg.platform,detail=f"user={msg.user_id} modality={msg.modality} reason={str(reason)[:200]}")
	def send_outbound(self,msg:MultimodalMessage,*,from_reply:bool=False)->tuple[bool,str]:
		try:adp=self.adapter(msg.platform)
		except KeyError:self._audit_outbound(msg,'failed',f"unknown-adapter:{msg.platform}");raise
		if not adp.enabled:
			with self._lock:self._blocked_count+=1
			self._audit_outbound(msg,'denied',f"adapter-disabled:{msg.platform}");return False,f"adapter-disabled:{msg.platform}"
		allow,reason=self.risk.pre_send(msg)
		if not allow:
			with self._lock:self._blocked_count+=1
			self._audit_outbound(msg,'denied',reason);return False,reason
		key=_platform_key(msg.platform);level=self.approval_policy.decide(CATEGORY_OUTBOUND,key=key)
		if level==LEVEL_DENY:
			with self._lock:self._blocked_count+=1
			self._audit_outbound(msg,'denied',f"approval-deny:{msg.platform}");return False,f"approval-deny:{msg.platform}"
		if from_reply and level==LEVEL_ASK:level=LEVEL_AUTO
		if level==LEVEL_ASK:
			if not self.approval_policy.consume_approval(CATEGORY_OUTBOUND,key=key,subject=msg.user_id):
				entry=self.approval_policy.request_approval(CATEGORY_OUTBOUND,key=key,subject=msg.user_id,detail=f"outbound {msg.platform} -> user={msg.user_id} modality={msg.modality}")
				with self._lock:self._blocked_count+=1
				self._audit_outbound(msg,'denied',f"needs-approval:{entry['id']}");return False,f"needs-approval:{entry['id']}"
		try:adp.send_outbound(msg)
		except Exception as exc:
			self.risk.on_failure(msg.platform)
			with self._lock:self._blocked_count+=1
			self._audit_outbound(msg,'failed',f"send-error:{type(exc).__name__}:{exc}");return False,f"send-error:{type(exc).__name__}:{exc}"
		with self._lock:self._outbound_count+=1
		self._audit_outbound(msg,'allowed','sent');return True,'sent'
	def set_approval_level(self,category:str,key:str='',level:str='ask',actor:str='user',confirmed:bool=False)->dict[str,Any]:return self.approval_policy.set_level(category,key=key,level=level,actor=actor,confirmed=confirmed)
	def resolve_approval(self,approval_id:str,allow:bool,actor:str='user')->dict[str,Any]|None:return self.approval_policy.resolve_approval(approval_id,allow,actor=actor)
	def list_pending_approvals(self)->list[dict[str,Any]]:return self.approval_policy.list_pending()
	def get_approval_policy(self)->dict[str,Any]:return self.approval_policy.get_policy()
	def reply(self,platform:str,user_id:str,text:str)->tuple[bool,str]:msg=MultimodalMessage(user_id=user_id,platform=platform,modality='text',payload=text);return self.send_outbound(msg,from_reply=True)
	def stats(self)->dict[str,Any]:
		with self._lock:return{'adapters':len(self.adapters),'inbound':self._inbound_count,'outbound':self._outbound_count,'blocked':self._blocked_count,'circuit_open':self.risk.circuit_open,'whitelist':sorted(self.risk.user_whitelist),'audit_log':str(self.audit_log.path),'runtime':self.agent_runtime.stats()}
