from __future__ import annotations;import argparse;import hashlib;import hmac;import ipaddress;import json;import os;import sys;import tempfile;import threading;import time;import uuid;from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer;from pathlib import Path;from typing import Any,Optional;_ROOT=Path(__file__).resolve().parent.parent;_BACKEND_DIR=_ROOT/'backend'
for _p in(str(_ROOT),str(_BACKEND_DIR)):
	if _p not in sys.path:sys.path.insert(0,_p)
from im.approval import CATEGORY_SANDBOX,LEVEL_ASK,LEVEL_DENY,ApprovalPolicy;from im.audit import AuditLog,outbound_decision,safe_append;from im.gateway import Gateway,MultimodalMessage;from im import brain;from harness.version import PRODUCT_VERSION;from im.agp_bridge import AGP_HUB,issue_credentials,verify_token,ws_accept,ws_frame,ws_read_frame,ws_text_frame;_AUDIT_LOG:AuditLog|None=None;_TAKEOVER:Any=None
def _sandbox_takeover_block()->str|None:
	global _TAKEOVER
	try:
		if _TAKEOVER is None:from backend.app.sandbox.provider import get_takeover;_TAKEOVER=get_takeover()
		lease=_TAKEOVER.active_lease()
		if lease is None:return None
		return f"工具执行失败：沙箱正被人工接管（takeover-active，持有人 {lease.holder}，原因 {lease.reason}，租约 {lease.id}，剩余 {lease.remaining_seconds()}s），自动执行已暂停，请等待接管释放后再试"
	except Exception as exc:print(f"[sandbox] 接管状态读取失败（已忽略，继续执行）：{exc}",file=sys.stderr,flush=True);return None
def _audit_log()->AuditLog:
	global _AUDIT_LOG
	if _AUDIT_LOG is None:_AUDIT_LOG=AuditLog()
	return _AUDIT_LOG
_APPROVAL_POLICY:ApprovalPolicy|None=None
def _approval_policy()->ApprovalPolicy:
	global _APPROVAL_POLICY
	if _APPROVAL_POLICY is None:_APPROVAL_POLICY=ApprovalPolicy()
	return _APPROVAL_POLICY
wx_ctx:dict[str,str]={}
def _wx_ctx_path()->str:import os as _os;d=_os.environ.get('TANGRAM_DATA',_os.path.expanduser('~/.tangram'));Path(d).mkdir(parents=True,exist_ok=True);return str(Path(d)/'wx_ctx.json')
def _wx_ctx_persist()->None:
	try:Path(_wx_ctx_path()).write_text(json.dumps(wx_ctx,ensure_ascii=False),encoding='utf-8')
	except OSError:pass
def _wx_ctx_restore()->None:
	try:
		p=Path(_wx_ctx_path())
		if p.is_file():wx_ctx.update(json.loads(p.read_text(encoding='utf-8')))
	except(OSError,ValueError):pass
_WEBHOOK_MAX_SKEW=3e2;_WEBHOOK_MAX_BODY=1<<20;_ASR_MAX_BODY=25<<20;_WEBHOOK_NONCES:dict[str,float]={};_WEBHOOK_NONCE_LOCK=threading.Lock()
def _client_is_loopback(handler:BaseHTTPRequestHandler)->bool:
	try:return ipaddress.ip_address(handler.client_address[0]).is_loopback
	except(ValueError,OSError,IndexError,AttributeError):return False
def _verify_webhook_hmac(headers,raw:bytes)->tuple[bool,str]:
	secret=os.environ.get('TANGRAM_WEBHOOK_SECRET','')
	if not secret:return False,'TANGRAM_WEBHOOK_SECRET 未配置'
	signature=headers.get('X-Tangram-Signature','');timestamp=headers.get('X-Tangram-Timestamp','');nonce=headers.get('X-Tangram-Nonce','')
	if not(signature and timestamp and nonce):return False,'missing-webhook-signature'
	try:skew=abs(time.time()-float(timestamp))
	except(TypeError,ValueError):return False,'bad-webhook-timestamp'
	if skew>_WEBHOOK_MAX_SKEW:return False,'stale-webhook-timestamp'
	material=(str(timestamp)+'\n'+str(nonce)+'\n').encode('utf-8')+raw;expected=hmac.new(secret.encode('utf-8'),material,hashlib.sha256).hexdigest()
	if not hmac.compare_digest(expected,str(signature)):return False,'bad-webhook-signature'
	now=time.time()
	with _WEBHOOK_NONCE_LOCK:
		for(k,ts)in list(_WEBHOOK_NONCES.items()):
			if now-ts>_WEBHOOK_MAX_SKEW*2:_WEBHOOK_NONCES.pop(k,None)
		if str(nonce)in _WEBHOOK_NONCES:return False,'replayed-webhook-nonce'
		_WEBHOOK_NONCES[str(nonce)]=now
	return True,'ok'
def _webhook_gate(handler:BaseHTTPRequestHandler,raw:bytes,*,strict_local:bool)->tuple[bool,str]:
	if _client_is_loopback(handler):return True,'loopback'
	if os.environ.get('TANGRAM_WEBHOOK_SECRET',''):return _verify_webhook_hmac(handler.headers,raw)
	if strict_local:return False,'non-loopback-webhook-rejected：请配置 TANGRAM_WEBHOOK_SECRET 并对请求做 HMAC 签名，或让桥进程只从 127.0.0.1 回调'
	return True,'endpoint-self-verified'
def _private_tmp_path(suffix:str)->str:
	d=Path(os.environ.get('TANGRAM_DATA')or str(Path.home()/'.tangram'))/'tmp';d.mkdir(parents=True,exist_ok=True,mode=448)
	try:os.chmod(d,448)
	except OSError:pass
	fd,path=tempfile.mkstemp(prefix='tga-',suffix=suffix,dir=str(d));os.close(fd)
	try:os.chmod(path,384)
	except OSError:pass
	return path
def _media_answer(items,kind:str,key:str)->str:q='请用简体中文描述这张图片的内容与关键信息。'if kind=='image'else'视频里发生了什么？用简体中文简述。';return brain.describe_media(items,q)
def _agent_reply(text:str,key:str)->str:
	def _llm(t:str)->str:ans=AGENT.answer(t,key);brain.remember_code(ans);return ans
	ans=brain_default.handle(text,key)if brain_default is not None else None
	if ans is None:ans=_llm(text)
	return ans or'（空回复）'
brain_default=brain.Brain()
def _bridge_reply(text:str,key:str,target:str,connector:str)->Optional[str]:
	if not text or not AGP_HUB.has_client(connector):return None
	try:reply=AGP_HUB.prompt(text,connector,target,timeout=float(os.environ.get('TANGRAM_AGP_TIMEOUT','180')))
	except Exception as exc:print(f"[agp] 手机端推理异常，回落本地 Agent：{exc}",flush=True);return None
	if reply:print(f"[agp] 由手机端模型回复（{len(reply)} 字，key={key}）",flush=True)
	return reply
def _scan_status(login_state:str,logged:bool)->str:
	if logged:return'confirmed'
	return{'waiting_scan':'waiting','scanned':'scanned','logged_in':'confirmed','expired':'expired','idle':'waiting'}.get(str(login_state),'waiting')
def _cloud_config()->tuple[str,str,str]|None:
	base=(os.environ.get('TANGRAM_API_BASE')or'').rstrip('/');key=os.environ.get('TANGRAM_API_KEY')or'';model=os.environ.get('TANGRAM_API_MODEL')or''
	if base and key and model:return base,key,model
	return None
_CLOUD_SYSTEM='你是 TGA（Tangram），一个简洁、诚实、有用的中文助手。你有真实可用的工具：sandbox（TGA 唯一的沙箱，Termux 式工作区终端：在你的专属工作区 /workspace 里执行 shell 命令，能读写工作区文件、运行 python3、建 venv 装包，文件会持久保存；看不到也改不了沙箱以外的东西，单条命令超时 60 秒）、current_time（查当前时间）、recall_memory（检索你和用户的历史对话记忆）、remember_note（把重要事项记入长期记忆）。需要计算、验证、执行代码或在沙箱里干活时必须调用 sandbox，不要心算或猜测；涉及当前时间先调 current_time；用户让你记住事情时调 remember_note。用户问股票/量化分析时调 quant_research 做真实计算，只做研究解读，严禁推荐买卖或承诺收益，回答末尾必须保留工具返回的风险提示。工具返回的是真实执行结果，据实转述，失败就如实说失败原因。'
def _cloud_post(cfg:tuple[str,str,str],payload:dict)->dict:
	base,key,_model=cfg;import urllib.request;from urllib.parse import urlsplit;parts=urlsplit(base)
	if parts.scheme not in('http','https')or not parts.hostname:raise ValueError('TANGRAM_API_BASE 必须是 http(s) 且带主机名')
	body=json.dumps(payload,ensure_ascii=False).encode('utf-8');req=urllib.request.Request(base+'/chat/completions',data=body,headers={'Content-Type':'application/json','Authorization':'Bearer '+key},method='POST')
	with urllib.request.urlopen(req,timeout=60)as resp:return json.loads(resp.read().decode('utf-8'))
def _cloud_answer(text:str)->str|None:
	cfg=_cloud_config()
	if cfg is None:return None
	_base,_key,model=cfg
	try:data=_cloud_post(cfg,{'model':model,'messages':[{'role':'system','content':_CLOUD_SYSTEM},{'role':'user','content':text}],'temperature':.7,'max_tokens':2048});content=str(data['choices'][0]['message']['content']).strip();return content or None
	except Exception as exc:print(f"[cloud] 云端推理失败，回落本地引擎：{exc}",flush=True);return None
_AGENT_TOOLS:list[dict]=[{'type':'function','function':{'name':'sandbox','description':'TGA 唯一的沙箱（Termux 式工作区）：在专属工作区 /workspace 里执行 shell 命令。可读写工作区文件、运行 python3、用 venv/pip 装包，可联网，文件持久保存；宿主已授权的目录会映射在 /host/<名称> 下（系统提示会列出），在那里的修改会真实作用到宿主文件；除此之外看不到宿主其他任何东西；单条命令超时 60 秒。','parameters':{'type':'object','properties':{'command':{'type':'string','description':'要执行的 shell 命令（在 /workspace 目录下运行）'}},'required':['command']}}},{'type':'function','function':{'name':'current_time','description':'查询当前本地时间与 UTC 时间（真实时钟）。','parameters':{'type':'object','properties':{}}}},{'type':'function','function':{'name':'recall_memory','description':'按关键词检索与用户的历史对话记忆，返回最相关的若干条真实记录。','parameters':{'type':'object','properties':{'query':{'type':'string','description':'检索关键词'}},'required':['query']}}},{'type':'function','function':{'name':'remember_note','description':'把一件重要事项写入长期核心记忆，之后可被 recall_memory 检索到。','parameters':{'type':'object','properties':{'text':{'type':'string','description':'要记住的事项'}},'required':['text']}}},{'type':'function','function':{'name':'quant_research','description':'AI 量化研究助手：对用户给出的历史收盘价序列做真实的技术指标（MA/EMA/RSI/MACD/布林带）与风险度量（年化波动率/最大回撤/夏普比率）计算，返回结构化结果并强制附带合规风险提示。仅供研究学习：不推荐买卖、不给目标价、不承诺收益、不代客交易；数据不足时如实报错，绝不编造。','parameters':{'type':'object','properties':{'prices':{'type':'array','items':{'type':'number'},'description':'历史收盘价数值数组（按时间顺序，至少 34 个点）'},'symbol':{'type':'string','description':'可选标的代码，如 600000.SH'}},'required':['prices']}}}]
def _sandbox_mounts()->list[dict]:
	from pathlib import Path;cfg_path=Path.home()/'.tangram'/'sandbox_mounts.json'
	try:data=json.loads(cfg_path.read_text(encoding='utf-8'))
	except(OSError,ValueError):return[]
	home=Path.home().resolve();denied_exact=[home,Path('/'),Path('/etc'),Path('/root')];denied_roots=[home/'.tangram',home/'.ssh',home/'.gnupg',home/'.aws',Path('/etc'),Path('/root'),Path('/run/hatch'),Path('/proc'),Path('/sys')];out:list[dict]=[]
	for item in data.get('mounts',[])if isinstance(data,dict)else[]:
		name=str(item.get('name')or'');host=str(item.get('host')or'');mode='ro'if item.get('mode')=='ro'else'rw'
		if not name.replace('-','').replace('_','').isalnum():continue
		try:resolved=Path(host).resolve()
		except(OSError,RuntimeError):continue
		if not resolved.is_dir():continue
		if resolved in denied_exact or any(resolved==d or str(resolved).startswith(str(d)+'/')for d in denied_roots):print(f"[sandbox] 拒绝映射敏感路径：{resolved}",flush=True);continue
		out.append({'name':name,'host':str(resolved),'mode':mode})
	return out
def _sandbox_exec(command:str,timeout_s:float=6e1)->str:
	blocked=_sandbox_takeover_block()
	if blocked is not None:return blocked
	import shlex;import subprocess;import tempfile;from pathlib import Path;ws=Path.home()/'.tangram'/'agent_ws';ws.mkdir(parents=True,exist_ok=True);root=Path.home()/'.tangram'/'agent_root';root.mkdir(parents=True,exist_ok=True);fd,cmd_path=tempfile.mkstemp(prefix='.agent_cmd_',suffix='.sh',dir=str(ws));os.close(fd)
	try:os.chmod(cmd_path,384)
	except OSError:pass
	Path(cmd_path).write_text(command,encoding='utf-8');cmd_name=os.path.basename(cmd_path);mount_lines=''
	for m in _sandbox_mounts():target=f"$R/host/{m['name']}";ro=' -o ro'if m['mode']=='ro'else'';mount_lines+=f'mkdir -p "{target}"\nmount --bind{ro} {shlex.quote(m["host"])} "{target}"\n'
	inner='\nset -e\nR="$AGENT_ROOT"; W="$AGENT_WS"\nmount -t tmpfs tmpfs "$R"\nmkdir -p "$R/usr" "$R/etc" "$R/workspace" "$R/proc" "$R/dev" "$R/tmp"\nln -s usr/bin "$R/bin"; ln -s usr/lib "$R/lib"; ln -s usr/lib64 "$R/lib64"\nmount --bind -o ro /usr "$R/usr"\nfor f in resolv.conf passwd group hosts nsswitch.conf localtime; do\n  if [ -e "/etc/$f" ]; then touch "$R/etc/$f"; mount --bind -o ro "/etc/$f" "$R/etc/$f" 2>/dev/null || true; fi\ndone\nif [ -d /etc/ssl ]; then mkdir -p "$R/etc/ssl"; mount --bind -o ro /etc/ssl "$R/etc/ssl" 2>/dev/null || true; fi\nmount --bind "$W" "$R/workspace"\n__MOUNT_LINES__\nif [ -d /run/hatch/egress-tls ]; then\n  mkdir -p "$R/run/hatch/egress-tls"\n  mount --bind -o ro /run/hatch/egress-tls "$R/run/hatch/egress-tls" 2>/dev/null || true\nfi\nmount -t proc proc "$R/proc" 2>/dev/null || true\nmount -t tmpfs tmpfs "$R/dev"\nfor d in null zero urandom full; do touch "$R/dev/$d"; mount --bind "/dev/$d" "$R/dev/$d"; done\nexport HOME=/workspace PATH=/usr/local/bin:/usr/bin:/bin TERM=dumb\nexec timeout -s KILL "__TIMEOUT__" /usr/sbin/chroot "$R" /bin/bash -c \'cd /workspace && bash "/workspace/__CMD_NAME__"\'\n';inner=inner.replace('__TIMEOUT__',str(int(timeout_s)));inner=inner.replace('__MOUNT_LINES__',mount_lines);inner=inner.replace('__CMD_NAME__',cmd_name);env=dict(os.environ,AGENT_ROOT=str(root),AGENT_WS=str(ws))
	try:
		proc=subprocess.run(['unshare','-rmpf','bash','-c',inner],capture_output=True,text=True,timeout=timeout_s+15,env=env);out=(proc.stdout or'')+(proc.stderr or'');out=out.strip()
		if proc.returncode==137:out=(out+f"\n[命令超时 {int(timeout_s)}s 已强杀]").strip()
		elif proc.returncode!=0:out=(out+f"\n[exit={proc.returncode}]").strip()
		return out[:4000]if out else'(无输出)'
	except subprocess.TimeoutExpired:return f"工具执行失败：命令超时（>{int(timeout_s)+15}s）已终止"
	finally:
		try:Path(cmd_path).unlink(missing_ok=True)
		except OSError:pass
def _exec_agent_tool(name:str,args:dict,svc)->str:
	try:
		if name=='sandbox':
			command=str(args.get('command')or'')
			if not command.strip():safe_append(_audit_log(),category='im.tool',action='sandbox',decision='denied',actor='agent',detail='tool=sandbox reason=empty-command');return'工具执行失败：command 为空'
			if os.name=='nt':safe_append(_audit_log(),category='im.tool',action='sandbox',decision='denied',actor='agent',detail='tool=sandbox reason=unsupported-platform');return'工具执行失败：网关的命名空间沙箱仅在 Linux 可用（依赖 unshare/chroot）。Windows 请改用 APP 内置沙箱，或在 WSL 中运行网关。'
			_approval=_approval_policy();_level=_approval.decide_sandbox(command)
			if _level==LEVEL_DENY:safe_append(_audit_log(),category='im.tool',action='sandbox',decision='denied',actor='agent',detail='tool=sandbox reason=approval-deny');return'工具执行失败：沙箱执行被审批策略拒绝（deny）'
			if _level==LEVEL_ASK:
				_first=command.split()[0][:40]if command.split()else'sandbox'
				if not _approval.consume_approval(CATEGORY_SANDBOX,subject=_first):_entry=_approval.request_approval(CATEGORY_SANDBOX,subject=_first,detail=f"tool=sandbox cmd={_first} chars={len(command)}");safe_append(_audit_log(),category='im.tool',action='sandbox',decision='denied',actor='agent',detail=f"tool=sandbox reason=needs-approval:{_entry['id']}");return f"工具执行失败：沙箱执行需人工批准 （needs-approval:{_entry['id']}），命令未执行"
			result=_sandbox_exec(command);last_line=result.rsplit('\n',1)[-1];failed=result.startswith('工具执行失败')or last_line.startswith('[exit=')or'已强杀'in last_line;safe_append(_audit_log(),category='im.tool',action='sandbox',decision='failed'if failed else'allowed',actor='agent',detail=f"tool=sandbox output_chars={len(result)}");return result
		if name=='current_time':from datetime import datetime,timezone;now=datetime.now();return f"本地时间：{now.strftime('%Y-%m-%d %H:%M:%S')}（星期{'一二三四五六日'[now.weekday()]}）；UTC：{datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%S')}"
		if name=='recall_memory':
			query=str(args.get('query')or'');lines:list[str]=[];tokens=[t for t in query.replace('，',' ').replace('？',' ').split()if t]
			for(_cid,ctext)in svc.memory.list_core():
				if not tokens or any(t in ctext for t in tokens)or any(w in ctext for w in(query[i:i+2]for i in range(max(0,len(query)-1)))):lines.append(f"- [核心记忆] {ctext}")
			for(entry,_score)in svc.memory.nearest_neighbors(query,k=4):
				if entry.text:lines.append(f"- {entry.role}: {entry.text}")
			if not lines:return'没有检索到相关记忆。'
			return'\n'.join(lines)[:2000]
		if name=='remember_note':
			note=str(args.get('text')or'').strip()
			if not note:return'工具执行失败：text 为空'
			core_id=svc.memory.core_commit(note);return f"已记入长期核心记忆（id={core_id}）：{note}"
		if name=='quant_research':
			from app.runtime.quant_research import InsufficientDataError,analyze;prices=args.get('prices')or[];symbol=str(args.get('symbol')or'UNKNOWN')
			if not isinstance(prices,list)or not prices:return'工具执行失败：prices 必须是非空的历史收盘价数组'
			try:return json.dumps(analyze(prices,symbol),ensure_ascii=False)
			except(InsufficientDataError,ValueError)as exc:return f"工具执行失败：{type(exc).__name__}: {exc}"
		return f"工具执行失败：未知工具 {name}"
	except Exception as exc:return f"工具执行失败：{type(exc).__name__}: {exc}"
def _cloud_agent_answer(text:str,svc)->str|None:
	cfg=_cloud_config()
	if cfg is None:return None
	_base,_key,model=cfg;mounts=_sandbox_mounts()
	if mounts:mount_note='当前已获宿主授权映射进沙箱的目录：'+'；'.join(f"/host/{m['name']}（{'只读'if m['mode']=='ro'else'可读写'}）"for m in mounts)+'。在这些目录里的操作会真实作用到宿主文件。'
	else:mount_note='当前没有已授权的宿主目录映射，沙箱只能操作自己的 /workspace。'
	messages:list[dict]=[{'role':'system','content':_CLOUD_SYSTEM+mount_note},{'role':'user','content':text}]
	try:
		for _step in range(6):
			data=_cloud_post(cfg,{'model':model,'messages':messages,'tools':_AGENT_TOOLS,'temperature':.7,'max_tokens':2048});msg=data['choices'][0]['message'];calls=msg.get('tool_calls')or[]
			if not calls:content=str(msg.get('content')or'').strip();return content or None
			messages.append(msg)
			for call in calls:
				fn=call.get('function')or{};name=str(fn.get('name')or'')
				try:args=json.loads(fn.get('arguments')or'{}')
				except(ValueError,TypeError):args={}
				result=_exec_agent_tool(name,args if isinstance(args,dict)else{},svc);print(f"[agent] 工具调用 {name} -> {result.splitlines()[0][:120]}",flush=True);messages.append({'role':'tool','tool_call_id':str(call.get('id')or''),'content':result})
		print('[agent] 工具循环达到步数上限，回落纯对话',flush=True);return None
	except Exception as exc:print(f"[agent] 工具循环失败，回落纯对话：{exc}",flush=True);return None
class AgentBridge:
	def __init__(self)->None:self._svc=None;self._lock=threading.Lock();self.mode='pending'
	def _ensure(self):
		with self._lock:
			if self._svc is None:
				data_dir=os.environ.get('TANGRAM_DATA')or str(Path.home()/'.tangram')
				try:from backend.app.runtime.agent_service import RuntimeService
				except ImportError:from app.runtime.agent_service import RuntimeService
				self._svc=RuntimeService(data_dir=data_dir)
				if _cloud_config()is not None:self.mode='cloud-agent'
				elif os.environ.get('TANGRAM_MODEL'):self.mode='native-llm'
				else:self.mode='deterministic-only'
			return self._svc
	def answer(self,text:str,session_key:str)->str:
		svc=self._ensure();cloud=_cloud_agent_answer(text,svc)or _cloud_answer(text)
		if cloud:
			with self._lock:
				try:svc.memory.add_turn('user',text,session_id=session_key);svc.memory.add_turn('assistant',cloud,session_id=session_key)
				except Exception:pass
			return cloud
		with self._lock:
			try:return''.join(svc.chat_stream(text,session_id=session_key)).strip()or'（空回复）'
			except Exception as exc:return f"[Tangram] 运行时暂不可用：{exc}"
AGENT=AgentBridge();wx_login:dict[str,Any]={'adapter':None,'route':None,'qrcode':'','state':'idle','lock':threading.Lock()};feishu_session:Any=None;feishu_client:dict[str,Any]={}
def _feishu_ensure()->Any:
	global feishu_session
	if feishu_session is None:from im.feishu_bot import FeishuBotSession;feishu_session=FeishuBotSession(on_connected=_feishu_on_connected)
	return feishu_session
def _feishu_on_connected(cred:dict[str,str])->None:
	def _run()->None:
		try:
			import lark_oapi as lark;from lark_oapi.api.im.v1 import CreateMessageRequest,CreateMessageRequestBody;client=lark.Client.builder().app_id(cred['client_id']).app_secret(cred['client_secret']).build()
			def on_message(data:Any)->None:
				try:
					event=getattr(data,'event',None);message=getattr(event,'message',None)
					if message is None or not getattr(message,'content',None):return
					content=json.loads(message.content or'{}');text=str(content.get('text')or'').strip()
					if not text:return
					msg=MultimodalMessage(user_id=str(getattr(message,'sender_id',{}).get('open_id','feishu')),platform='feishu',modality='text',payload=text,ts=time.time());answer=_agent_reply(text,f"feishu:{msg.user_id}")if text else''
					if answer:req=CreateMessageRequest.builder().receive_id_type('open_id').request_body(CreateMessageRequestBody.builder().receive_id(msg.user_id).msg_type('text').content(json.dumps({'text':answer},ensure_ascii=False)).build()).build();client.im.v1.message.create(req)
				except Exception as exc:print(f"[feishu] 处理消息失败：{exc}",flush=True)
			handler=lark.EventDispatcherHandler.builder('','').register_p2_im_message_receive_v1(on_message).build();ws=lark.ws.Client(cred['client_id'],cred['client_secret'],event_handler=handler,log_level=lark.LogLevel.INFO);feishu_client['ws']=ws;print('[feishu] 长连接启动',flush=True);ws.start()
		except Exception as exc:print(f"[feishu] 长连接启动失败：{exc}",flush=True)
	threading.Thread(target=_run,daemon=True,name='feishu-longconn').start()
def _start_wechat_loop(wx,route)->None:
	def _loop():
		print('[wx] getupdates 接收循环启动',flush=True)
		while True:
			try:
				msgs,_=wx.get_updates(timeout=35)
				if msgs:route(msgs)
			except Exception as exc:print(f"[wx] getupdates 本轮失败，1s 后重试：{exc}",flush=True);time.sleep(1.)
	threading.Thread(target=_loop,daemon=True,name='wx-getupdates').start()
def _qr_png_bytes(content:str)->Optional[bytes]:
	try:import io;import segno;buf=io.BytesIO();segno.make(content,error='m').save(buf,kind='png',scale=8);return buf.getvalue()
	except Exception:return None
_ASR_FN:Any=None
def module_asr():
	global _ASR_FN
	if _ASR_FN is None:
		try:
			import sys;backend_dir=str(_ROOT/'backend')
			if backend_dir not in sys.path:sys.path.insert(0,backend_dir)
			from voice.asr import whisper_transcriber;fn=whisper_transcriber(model_size=os.environ.get('TANGRAM_ASR_MODEL','base'),language=os.environ.get('TANGRAM_ASR_LANG','zh')or None)
			if fn is None:raise RuntimeError('whisper 后端不可用')
			_ASR_FN=fn
		except Exception as exc:_ASR_FN=False;print(f"[asr] 降级：{exc}",flush=True)
	return _ASR_FN
def extract_text(msg:MultimodalMessage)->str:
	if msg.modality=='text':
		if isinstance(msg.payload,dict):return str(msg.payload.get('text')or'')
		return str(msg.payload or'')
	if msg.modality=='voice'and isinstance(msg.payload,dict):
		hint=str(msg.payload.get('text')or'').strip();url=str(msg.payload.get('url')or'');asr=module_asr()
		if asr is not False and url:
			try:
				with brain.safe_urlopen(url,timeout=15)as resp:data=resp.read(10*1024*1024+1)
				if len(data)>10*1024*1024:raise ValueError('音频数据超过 10MiB 上限')
				pcm16k=to_pcm16k(data)
				if pcm16k is not None:
					got=asr(pcm16k)
					if got:return got
			except Exception as exc:print(f"[asr] 转写失败：{exc}",flush=True)
		return hint or'（语音未能转写）'
	if msg.modality=='image'and isinstance(msg.payload,dict):return''
	return str(msg.payload or'')
def to_pcm16k(data:bytes)->Optional[bytes]:
	import subprocess
	if data[:4]==b'RIFF':
		import io;import wave
		try:
			with wave.open(io.BytesIO(data))as w:
				if w.getframerate()==16000 and w.getnchannels()==1 and w.getsampwidth()==2:return w.readframes(w.getnframes())
		except Exception:pass
	try:
		proc=subprocess.run(['ffmpeg','-loglevel','error','-i','pipe:0','-f','s16le','-ac','1','-ar','16000','pipe:1'],input=data,capture_output=True,timeout=30)
		if proc.returncode==0 and proc.stdout:return proc.stdout
	except(FileNotFoundError,subprocess.TimeoutExpired):pass
	return None
class Handler(BaseHTTPRequestHandler):
	protocol_version='HTTP/1.1';gateway:Gateway=None;server_base:str=''
	def _send(self,code:int,body:bytes,ctype:str='application/json; charset=utf-8')->None:self.send_response(code);self.send_header('Content-Type',ctype);self.send_header('Content-Length',str(len(body)));self.send_header('Cache-Control','no-store');self.send_header('Connection','close');self.end_headers();self.wfile.write(body);self.close_connection=True
	def _json(self,obj:Any,code:int=200)->None:self._send(code,json.dumps(obj,ensure_ascii=False).encode())
	def log_message(self,fmt:str,*args:Any)->None:return
	def _ws_host(self)->str:return os.environ.get('TANGRAM_PUBLIC_HOST')or self.headers.get('Host')or f"127.0.0.1:{self.server.server_port}"
	def _agp_websocket(self)->None:
		from urllib.parse import parse_qs,urlparse;qs=parse_qs(urlparse(self.path).query);token=(qs.get('token')or[''])[0];cred=verify_token(token)
		if cred is None:return self._json({'ok':False,'error':'invalid-agp-token：请先在 APP 里完成扫码登录'},401)
		connector=(qs.get('connector')or[cred.get('connector')or''])[0]or'wechat';key=self.headers.get('Sec-WebSocket-Key')or''
		if not key:return self._json({'ok':False,'error':'missing-websocket-key'},400)
		handshake=f"""HTTP/1.1 101 Switching Protocols\r
Upgrade: websocket\r
Connection: Upgrade\r
Sec-WebSocket-Accept: {ws_accept(key)}\r
\r
"""
		try:self.wfile.write(handshake.encode('ascii'));self.wfile.flush()
		except OSError:return
		self.close_connection=True;sock=self.connection;send_lock=threading.Lock();AGP_HUB.register(connector,sock,send_lock)
		try:
			while True:
				opcode,data=ws_read_frame(self.rfile.read)
				if opcode==8:break
				if opcode==9:
					with send_lock:sock.sendall(ws_frame(10,data))
					continue
				if opcode==10:continue
				if opcode not in(1,2):continue
				try:env=json.loads(data.decode('utf-8'))
				except(ValueError,UnicodeDecodeError):continue
				if not isinstance(env,dict):continue
				if env.get('method')=='ping':
					pong={'msg_id':str(uuid.uuid4()),'method':'ping','payload':{'ts':int(time.time()*1000)}}
					with send_lock:sock.sendall(ws_text_frame(json.dumps(pong).encode()))
					continue
				AGP_HUB.on_app_message(env)
		except(ConnectionError,OSError,ValueError):pass
		finally:
			AGP_HUB.unregister(connector,sock,send_lock)
			try:
				with send_lock:sock.sendall(ws_frame(8,b''))
			except OSError:pass
	def do_GET(self)->None:
		path=self.path.split('?',1)[0]
		if path=='/ws'and(self.headers.get('Upgrade')or'').lower()=='websocket':return self._agp_websocket()
		if path in('/','/index.html'):return self._dashboard()
		if path=='/api/status':
			adp={n:{'enabled':a.enabled,'name':a.name}for(n,a)in self.gateway.adapters.items()};qq_off=self.gateway.adapters.get('qq_official')
			if qq_off is not None and hasattr(qq_off,'status'):adp['qq_official'].update(qq_off.status())
			stats=self.gateway.stats();return self._json({'product':'Tangram IM Gateway','version':PRODUCT_VERSION,'running':self.gateway.running,'adapters':adp,'inbound_count':stats['inbound'],'outbound_count':stats['outbound'],'blocked_count':stats['blocked'],'circuit_open':stats['circuit_open'],'runtime':stats['runtime'],'agent_mode':AGENT.mode,'onebot_base':self.server_base,'time':time.strftime('%F %T')})
		if path=='/api/login/qq/qr':return self._qq_login_qr()
		if path=='/api/login/qq/status':return self._qq_login_status()
		if path=='/api/login/whatsapp/qr':return self._whatsapp_qr()
		if path=='/api/login/whatsapp/status':return self._whatsapp_status()
		if path=='/api/models/store':
			from urllib.parse import urlparse,parse_qs;qs=parse_qs(urlparse(self.path).query)
			try:from backend.app.models.store import ModelStoreError,search_models
			except ImportError:from app.models.store import ModelStoreError,search_models
			try:res=search_models((qs.get('q')or[''])[0])
			except ModelStoreError as exc:return self._json({'ok':False,'error':str(exc)},502)
			return self._json({'ok':True,'source':'ModelScope 魔搭社区','count':len(res),'models':res})
		if path=='/api/login/wechat/qr':return self._wechat_login_qr()
		if path=='/api/login/wechat/status':return self._wechat_login_status()
		if path=='/api/login/feishu/qr':return self._feishu_login_qr()
		if path=='/api/login/feishu/status':return self._feishu_login_status()
		if path=='/get_bot_qrcode':return self._get_bot_qrcode()
		if path=='/api/discover':return self._json({'ok':True,'product':'Tangram IM Gateway','version':PRODUCT_VERSION})
		return self._json({'error':'not-found'},404)
	def do_POST(self)->None:
		path=self.path.split('?',1)[0];is_asr=path=='/api/asr';max_body=_ASR_MAX_BODY if is_asr else _WEBHOOK_MAX_BODY
		try:n=int(self.headers.get('Content-Length')or 0)
		except ValueError:n=0
		if n<0 or n>max_body:return self._json({'error':'payload-too-large-or-invalid'},413)
		raw=self.rfile.read(n)if n else b'{}'
		try:body=json.loads(raw.decode('utf-8','replace')or'{}')
		except Exception:return self._json({'error':'bad-json'},400)
		if path in('/webhook/qq_napcat','/webhook/whatsapp'):
			ok,reason=_webhook_gate(self,raw,strict_local=True)
			if not ok:return self._json({'error':'unauthorized-webhook','reason':reason},403)
		if path=='/webhook/qq_napcat':return self._webhook_onebot(body)
		if path=='/webhook/whatsapp':return self._webhook_whatsapp(body)
		if path=='/webhook/qq_openapi':return self._webhook_qq_openapi(body)
		if path=='/webhook/wechat_official':return self._webhook_wechat(body)
		if path=='/api/login/feishu/cancel':return self._feishu_cancel()
		if is_asr:return self._asr_transcribe(body)
		return self._json({'error':'not-found'},404)
	def _asr_transcribe(self,body:dict)->None:
		ok,reason=_webhook_gate(self,json.dumps(body,ensure_ascii=False).encode(),strict_local=True)
		if not ok:return self._json({'ok':False,'error':'unauthorized','reason':reason},403)
		audio_b64=str(body.get('audio_b64')or body.get('audio')or'')
		if not audio_b64:return self._json({'ok':False,'error':'empty-audio'},400)
		try:import base64 as _b64;data=_b64.b64decode(audio_b64,validate=True)
		except Exception:return self._json({'ok':False,'error':'bad-base64'},400)
		if not data:return self._json({'ok':False,'error':'empty-audio'},400)
		if len(data)>18<<20:return self._json({'ok':False,'error':'audio-too-large'},413)
		try:
			import sys;bd=str(_ROOT/'backend')
			if bd not in sys.path:sys.path.insert(0,bd)
			from voice.asr import AsrUnavailable,transcribe_audio;text=transcribe_audio(data)
		except AsrUnavailable as exc:return self._json({'ok':False,'error':'asr-unavailable','hint':str(exc)},503)
		except Exception as exc:return self._json({'ok':False,'error':'asr-failed','reason':str(exc)[:400]},500)
		if not text or not text.strip():return self._json({'ok':False,'error':'empty-transcript'},422)
		return self._json({'ok':True,'text':text.strip()})
	def _get_bot_qrcode(self)->None:
		from urllib.parse import parse_qs,urlparse;qs=parse_qs(urlparse(self.path).query);platform=(qs.get('platform')or['qq'])[0]
		if platform!='qq':return self._json({'ok':False,'hint':f"get_bot_qrcode 目前仅支持 platform=qq（收到 {platform}）"},400)
		url=os.environ.get('TANGRAM_QQ_CONSOLE_URL','https://q.qq.com/');png=_qr_png_bytes(url)
		if png is not None:return self._send(200,png,'image/png')
		return self._json({'ok':True,'render':'text-only','platform':'qq','qrcode':url,'qrcode_img_content':url,'hint':'码内容为 QQ 开放平台机器人创建页真实 URL（扫码打开官方创建/授权页）；装 segno 后本端点直接返回 PNG 二维码'})
	def _onebot_get(self,action:str,params:Optional[dict]=None)->tuple[Optional[dict],str]:
		from.util import NetClient;net=NetClient(base_url=self.server_base,timeout=8);data,why=net.get_json(f"/{action}",params or{})
		if data is not None:return data,why
		return net.get_json(f"/onebot/v11/{action}",params or{})
	def _qq_login_qr(self)->None:
		data,why=self._onebot_get('get_login_qrcode',{'type':'1'})
		if data is not None:
			url=(data.get('data')or{}).get('url')or(data.get('data')or{}).get('qrcode')or''
			if url:
				png=_qr_png_bytes(url)
				if png is not None:session=uuid.uuid4().hex[:12];self.gateway.accounts.begin_scan('qq_napcat',session);return self._send(200,png,'image/png')
				return self._json({'ok':True,'render':'text-only','url':url})
		cache=os.environ.get('NAPCAT_QR_CACHE','')
		if cache and os.path.isfile(cache):
			try:
				with open(cache,'rb')as f:png=f.read()
				if png:self.gateway.accounts.begin_scan('qq_napcat',uuid.uuid4().hex[:12]);return self._send(200,png,'image/png')
			except OSError:pass
		return self._json({'ok':False,'reason':why,'hint':'NapCat 未提供二维码：需 NapCat 进程在线且控制台已生成登录二维码（本服务不伪造二维码）。'},503)
	def _qq_login_status(self)->None:
		data,why=self._onebot_get('get_login_info')
		if data is None:print(f"[qq] get_login_info 暂不可达：{why}",flush=True);return self._json({'ok':True,'online':False,'status':'waiting'})
		d=data.get('data')or{};online=bool(d.get('user_id'))
		if online:self.gateway.accounts.mark_connected('qq_napcat',str(d.get('user_id')),True)
		out={'ok':True,'online':online,'user_id':d.get('user_id'),'nickname':d.get('nickname'),'status':'confirmed'if online else'waiting'}
		if online:out.update(issue_credentials(self._ws_host(),'qq'))
		return self._json(out)
	def _webhook_onebot(self,body:dict)->None:
		if body.get('post_type')!='message':return self._json({'ignored':body.get('post_type')})
		try:msg=self.gateway.handle_inbound(body,'qq_napcat')
		except Exception as exc:return self._json({'error':str(exc)},500)
		if msg.modality=='image'and isinstance(msg.payload,dict):answer=_media_answer([msg.payload],'image',f"qq:{msg.user_id}")
		else:text=extract_text(msg);answer=_bridge_reply(text,f"qq:{msg.user_id}",msg.user_id,'qq')or _agent_reply(text,f"qq:{msg.user_id}")if text else'（没听清/没识别到内容，换个说法试试）'
		modality,payload='text',answer;want_voice=msg.modality=='voice'or answer.startswith('语音：')or answer.startswith('用语音说')
		if want_voice:
			say=answer.split('：',1)[-1]if answer.startswith(('语音：','用语音说'))else answer;wav=_private_tmp_path('.wav');from im.brain import synth_speech
			if synth_speech(say,wav):modality,payload='voice',{'file':wav}
		reply=MultimodalMessage(user_id=msg.user_id,platform='qq_napcat',modality=modality,payload=payload,ts=time.time());ok,reason=self.gateway.send_outbound(reply,from_reply=True);self._json({'ok':ok,'reason':reason,'reply_chars':len(answer)})
	def _webhook_wechat(self,body:dict)->None:
		adp=self.gateway.adapters.get('wechat_official');sig,ts,nonce=self.headers.get('X-Tangram-Signature',''),self.headers.get('X-Tangram-Timestamp',''),self.headers.get('X-Tangram-Nonce','')
		if adp is None or not adp.verify_message_signature(sig,ts,nonce,json.dumps(body,ensure_ascii=False,sort_keys=True)):return self._json({'error':'bad-signature'},403)
		try:msg=self.gateway.handle_inbound(body,'wechat_official')
		except Exception as exc:return self._json({'error':str(exc)},500)
		answer=_agent_reply(str(msg.payload),f"wx:{msg.user_id}");self.gateway.send_outbound(MultimodalMessage(user_id=msg.user_id,platform='wechat_official',modality='text',payload=answer,ts=time.time(),from_reply=True));self._json({'ok':True})
	def _webhook_qq_openapi(self,body:dict)->None:
		from.adapters.qq_openapi import QQOpenAPIAdapter;adp=self.gateway.adapters.get('qq_openapi')
		if adp is None or not getattr(adp,'ready',False):return self._json({'ok':False,'hint':'qq_openapi 未配置凭据（TANGRAM_QQ_APPID/SECRET）'},503)
		encrypted=isinstance(body.get('data'),str)and bool(body.get('nonce'))
		if not encrypted:
			debug_ok=os.environ.get('TANGRAM_QQ_ALLOW_PLAIN','')=='1'and _client_is_loopback(self)
			if not debug_ok:return self._json({'ok':False,'reason':'plaintext-callback-rejected','hint':'QQ 官方回调必须是 nonce+data 加密包；如需本机调试，请显式设置 TANGRAM_QQ_ALLOW_PLAIN=1 且仅从 127.0.0.1 调用'},403)
			event=body
		else:
			event=QQOpenAPIAdapter.decrypt_callback(body,adp.client_secret)
			if event is None:return self._json({'ok':False,'reason':'decrypt-failed'},400)
		etype=str(event.get('type')or'')
		if etype in('URL_VALIDATION','aes/0')or event.get('plain_token')and not etype:
			if not _client_is_loopback(self)and not(self.headers.get('X-Signature-Ed25519')or self.headers.get('X-Tangram-Signature')):return self._json({'ok':False,'reason':'unauthenticated-validation'},403)
			return self._json({'plain_token':event.get('plain_token','')})
		if etype not in('C2C_MESSAGE_CREATE','GROUP_AT_MESSAGE_CREATE'):return self._json({'ignored':etype or'unknown'})
		try:msg=self.gateway.handle_inbound(event,'qq_openapi')
		except Exception as exc:return self._json({'error':str(exc)},500)
		text=extract_text(msg);answer=_agent_reply(text,f"qq2:{msg.user_id}")if text else'（未识别到内容）';ok,reason=self.gateway.send_outbound(MultimodalMessage(user_id=msg.user_id,platform='qq_openapi',modality='text',payload={'text':answer,'msg_id':str((event.get('content')or{}).get('id')or''),'scope':'groups'if etype=='GROUP_AT_MESSAGE_CREATE'else'users'},ts=time.time(),from_reply=True));self._json({'ok':ok,'reason':reason})
	def _webhook_whatsapp(self,body:dict)->None:
		try:msg=self.gateway.handle_inbound(body,'whatsapp_baileys')
		except Exception as exc:return self._json({'error':str(exc)},500)
		text=extract_text(msg);answer=_agent_reply(text,f"wa:{msg.user_id}")if text else'（未识别到有效内容）';ok,reason=self.gateway.send_outbound(MultimodalMessage(user_id=msg.user_id,platform='whatsapp_baileys',modality='text',payload=answer,ts=time.time(),from_reply=True));self._json({'ok':ok,'reason':reason})
	def _wechat_login_qr(self)->None:
		wx=wx_login.get('adapter')
		if wx is None:return self._json({'ok':False,'hint':'微信渠道未装配'},500)
		if wx.has_token:return self._json({'ok':True,'already_logged_in':True,'hint':'本机已有登录凭据；如需换号请删除 TANGRAM_DATA/weixin_ilink.json 后重试'})
		qrcode,url,why=wx.fetch_qr()
		if not qrcode or not url:return self._json({'ok':False,'reason':why,'hint':'iLink 接口未返回二维码（网络或平台侧限制），本服务不伪造'},503)
		with wx_login['lock']:wx_login['qrcode']=qrcode;wx_login['state']='waiting_scan'
		if wx_login.get('watcher')is None:wx_login['watcher']=threading.Thread(target=self._wechat_watch_login,daemon=True,name='wx-login-watch');wx_login['watcher'].start()
		png=_qr_png_bytes(url)
		if png is None:return self._json({'ok':True,'render':'text-only','url':url})
		return self._send(200,png,'image/png')
	@staticmethod
	def _wechat_watch_login()->None:
		wx=wx_login['adapter']
		while wx is not None and not wx.has_token:
			with wx_login['lock']:qrcode=wx_login.get('qrcode','')
			if not qrcode:time.sleep(1);continue
			resp=wx.poll_qr_status(qrcode);status=str(resp.get('status')or'wait')
			if status in('expired','expire','timeout','cancelled','canceled'):
				with wx_login['lock']:wx_login['state']='expired';wx_login['qrcode']='';wx_login['watcher']=None
				print('[wx] 二维码已过期，监视结束（等待重新申请）',flush=True);return
			wx_login['state']={'scaned':'scanned','scanned':'scanned','confirmed':'logged_in','success':'logged_in'}.get(status,'waiting_scan')
			if wx.has_token:
				wx_login['state']='logged_in';route=wx_login.get('route')
				if route is not None:_start_wechat_loop(wx,route)
				print('[wx] 登录成功，接收循环已启动',flush=True);return
			time.sleep(1)
	def _wechat_login_status(self)->None:
		wx=wx_login.get('adapter');logged=bool(wx and wx.has_token);state=str(wx_login.get('state','idle'));out={'ok':True,'logged_in':logged,'bot_id':wx.bot_id if wx else'','login_state':state,'status':_scan_status(state,logged),'nickname':wx.bot_id if wx else''}
		if logged:out.update(issue_credentials(self._ws_host(),'wechat'))
		return self._json(out)
	def _whatsapp_qr(self)->None:
		qr_path=os.environ.get('WHATSAPP_QR','/root/wa-bridge/whatsapp_qr.png')
		if os.path.isfile(qr_path)and time.time()-os.path.getmtime(qr_path)<300:
			with open(qr_path,'rb')as f:return self._send(200,f.read(),'image/png')
		return self._json({'ok':False,'hint':'WhatsApp 桥进程未运行或已登录（登录成功后二维码失效属正常）。启动：node scripts/whatsapp-bridge/bridge.mjs'},503)
	def _whatsapp_status(self)->None:
		adp=self.gateway.adapters.get('whatsapp_baileys')
		if adp is None:return self._json({'registered':False})
		data,why=adp.bridge_status();return self._json(data if data is not None else{'online':False,'reason':why})
	def _feishu_login_qr(self)->None:
		snap=_feishu_ensure().begin()
		if not snap.get('ok'):return self._json(snap,503)
		qr_url=snap.get('qr_url','')
		if not qr_url and not snap.get('already_logged_in'):return self._json({'ok':False,'reason':snap.get('error')or'尚无可用的官方验证链接','hint':snap.get('error')or'稍后重试'},503)
		out:dict[str,Any]={'ok':True,'qr_content':qr_url,'expires_in':snap.get('expire_in',300)or 300,'status':snap.get('status','waiting')}
		if snap.get('already_logged_in'):out['already_logged_in']=True
		png=_qr_png_bytes(qr_url)if qr_url else None
		if png is not None:return self._send(200,png,'image/png')
		return self._json(out)
	def _feishu_login_status(self)->None:
		snap=_feishu_ensure().snapshot();out=dict(snap)
		if snap.get('logged_in'):out.update(issue_credentials(self._ws_host(),'feishu'))
		return self._json(out)
	def _feishu_cancel(self)->None:
		from im.feishu_bot import clear_credentials;session=_feishu_ensure()
		with session._lock:session.state,session.qr_url,session.error='idle','',''
		clear_credentials();return self._json({'ok':True,'status':'idle'})
	def _dashboard(self)->None:html='<!doctype html><html lang="zh"><head><meta charset="utf-8">\n<title>Tangram IM 接入面板</title><style>\nbody{font-family:system-ui;background:#0d1117;color:#e6edf3;margin:0;padding:32px}\n.card{background:#161b22;border:1px solid #30363d;border-radius:12px;padding:20px;margin:12px 0;max-width:720px}\nh1{font-size:22px} h3{margin-top:0} img.qr{width:260px;height:260px;border-radius:8px;background:#fff;padding:8px}\n.muted{color:#8b949e;font-size:13px} button{background:#238636;color:#fff;border:0;border-radius:8px;padding:10px 18px;font-size:15px;cursor:pointer;margin-top:6px}\ncode{background:#21262d;padding:2px 6px;border-radius:4px}\n</style></head><body>\n<h1>檀阁瑞木 Tangram · IM 接入面板</h1>\n<div class="card" id="st">状态加载中…</div>\n<div class="card"><h3>微信（iLink Bot 官方协议 · 腾讯官方开源 openclaw-weixin 同款端点）</h3>\n<div id="wxbox" class="muted">加载中…</div><button onclick="wxLogin()">获取微信登录二维码</button></div>\n<div class="card"><h3>QQ 扫码接入（NapCat / OneBot v11 · 真实登录二维码，2 分钟自动刷新）</h3>\n<div id="qqbox" class="muted">加载中…</div></div>\n<div class="card"><h3>WhatsApp（Baileys · OpenClaw 官方同款协议，需境外网络出口）</h3>\n<div id="wabox" class="muted">加载中…</div></div>\n<div class="card"><h3>Telegram（Bot API 长轮询 · OpenClaw 官方同款渠道，需境外出口 + Bot Token）</h3><div id="tgbox" class="muted"></div></div>\n<div class="card"><h3>微信旧渠道（公众号 / ClawBot 回调模式）</h3><p class="muted">在你自己的平台服务端配置回调到\n<code>POST /webhook/wechat_official</code>（带 HMAC 签名头），验签通过后进入同一 Agent 管线。</p></div>\n<script>\nasync function refresh(){const r=await fetch(\'/api/status\').then(x=>x.json());\ndocument.getElementById(\'st\').innerHTML=\'<b>网关</b>：\'+(r.running?\'运行中\':\'已停止\')+\n\' ｜ Agent：<b>\'+r.agent_mode+\'</b><br>渠道：\'+Object.keys(r.adapters).map(a=>a+(r.adapters[a].enabled?\'(启)\':\'(停)\')).join(\'、\')+\n\'<br>入站 \'+r.inbound_count+\' / 出站 \'+r.outbound_count+\' / 拦截 \'+r.blocked_count;}\nasync function qq(){const r=await fetch(\'/api/login/qq/qr\');\nif(r.ok){document.getElementById(\'qqbox\').innerHTML=\'<img class=qr src="/api/login/qq/qr?x=\'+Date.now()+\'"><br><span class="muted">用 QQ 手机版扫码；NapCat 在线时每 2 分钟自动刷新</span>\';}\nelse{const j=await r.json();document.getElementById(\'qqbox\').innerHTML=\'<span class=muted>\'+j.hint+\'</span>\';}}\nlet wxState=\'idle\';\nasync function wxStatus(){const s=await fetch(\'/api/login/wechat/status\').then(x=>x.json());wxState=s.login_state;\nif(s.logged_in){document.getElementById(\'wxbox\').innerHTML=\'<b>已登录（bot_id \'+ (s.bot_id?s.bot_id.slice(0,10)+\'…\':\'\') +\'）</b><br><span class=muted>消息接收循环运行中，私信即达本地模型</span>\';return;}\nif(wxState===\'waiting_scan\'||wxState===\'scanned\'){document.getElementById(\'wxbox\').innerHTML=\'<img class=qr src="/api/login/wechat/qr?x=\'+Date.now()+\'">\'+(wxState===\'scanned\'?\'<br><b>已扫码，请在手机上确认</b>\':\'<br><span class=muted>用手机微信扫码并确认授权</span>\');}}\nasync function wxLogin(){const r=await fetch(\'/api/login/wechat/qr\');\nif(r.ok){document.getElementById(\'wxbox\').innerHTML=\'<img class=qr src="/api/login/wechat/qr?x=\'+Date.now()+\'"><br><span class=muted>用手机微信扫码并确认授权</span>\';}\nelse{const j=await r.json();document.getElementById(\'wxbox\').innerHTML=\'<span class=muted>\'+(j.hint||j.reason||\'获取失败\')+\'</span>\';}}\nasync function wa(){const r=await fetch(\'/api/login/whatsapp/qr\');\nif(r.ok){document.getElementById(\'wabox\').innerHTML=\'<img class=qr src="/api/login/whatsapp/qr?x=\'+Date.now()+\'"><br><span class="muted">WhatsApp→设备配对→扫码</span>\';}\nelse{const s=await fetch(\'/api/login/whatsapp/status\').then(x=>x.json());\ndocument.getElementById(\'wabox\').innerHTML=s.online?\'<b>已登录</b>\':(\'<span class=muted>\'+(s.hint||s.reason||\'桥未运行（本机无国际网络出口，境外机房可用）\')+\'</span>\');}}\nasync function tg(){const r=await fetch(\'/api/status\').then(x=>x.json());\nconst on=r.adapters.telegram&&r.adapters.telegram.enabled;\ndocument.getElementById(\'tgbox\').innerHTML=on?\'<b>已启用</b>\':\'<span class=muted>未配置 TANGRAM_TG_TOKEN（暂不启用，不伪造连接）</span>\';}\nasync function tick(){try{await refresh();await qq();await wxStatus();await wa();await tg();}catch(e){}}\ntick();setInterval(tick,8000);\n</script></body></html>';self._send(200,html.encode(),'text/html; charset=utf-8')
def build_gateway(onebot_base:str,napcat_token:str)->Gateway:
	gw=Gateway(approval_policy=_approval_policy());gw.register_default_adapters();from.adapters.telegram_bot import TelegramBotAdapter;from.adapters.wechat_ilink import WeChatILinkAdapter;from.adapters.whatsapp_baileys import WhatsAppBaileysAdapter;adp=gw.adapters.get('qq_napcat')
	if adp is not None:
		adp.onebot_base=onebot_base;adp.access_token=napcat_token or adp.access_token
		def _route_onebot_ws(event:dict)->None:
			try:
				msg=gw.handle_inbound(event,'qq_napcat');text=extract_text(msg);answer=_bridge_reply(text,f"qq:{msg.user_id}",msg.user_id,'qq')or _agent_reply(text,f"qq:{msg.user_id}")if text else'（没听清/没识别到内容，换个说法试试）';ok,reason=gw.send_outbound(MultimodalMessage(user_id=msg.user_id,platform='qq_napcat',modality='text',payload=answer,ts=time.time(),from_reply=True))
				if not ok:print(f"[qq-napcat-ws] 回复发送失败：{reason}",flush=True)
			except Exception as exc:print(f"[qq-napcat-ws] 事件处理失败：{exc}",flush=True)
		adp.set_event_handler(_route_onebot_ws)
	wa=WhatsAppBaileysAdapter(bridge_base=os.environ.get('WA_BRIDGE','http://127.0.0.1:50433'));gw.register(wa);tg=TelegramBotAdapter();gw.register(tg)
	if tg.ready:tg.enabled=True
	def _route_tg(update:dict)->None:
		try:msg=gw.handle_inbound(update,'telegram');answer=_agent_reply(str(msg.payload),f"tg:{msg.user_id}");gw.send_outbound(MultimodalMessage(user_id=msg.user_id,platform='telegram',modality='text',payload=answer,ts=time.time(),from_reply=True))
		except Exception as exc:print(f"[tg] 处理失败：{exc}",flush=True)
	tg.start_polling(_route_tg)
	def _deliver(key:str,text:str)->None:
		chan,_,uid=key.partition(':');plat={'wx':'wechat_ilink','qq':'qq_napcat','qq2':'qq_openapi','wa':'whatsapp_baileys','tg':'telegram'}.get(chan)
		if not plat or not uid:return
		payload:Any=text
		if plat=='wechat_ilink':payload={'text':text,'context_token':wx_ctx.get(uid,'')}
		elif plat=='qq_openapi':payload={'text':text,'msg_id':'','scope':'users'}
		ok,reason=gw.send_outbound(MultimodalMessage(user_id=uid,platform=plat,modality='text',payload=payload,ts=time.time()));safe_append(_audit_log(),category='im.proactive',action='deliver',decision=outbound_decision(ok,reason),actor=plat,detail=f"chan={chan} user={uid} reason={str(reason)[:200]}")
	brain_default.deliver=_deliver;brain_default._stop.clear();brain_default._ensure_timer();wx=WeChatILinkAdapter();gw.register(wx);wx_login['adapter']=wx;from.adapters.qq_openapi import QQOpenAPIAdapter;qq=QQOpenAPIAdapter();gw.register(qq)
	if qq.ready:qq.enabled=True
	qq_ws=gw.adapters.get('qq_official')
	if qq_ws is not None and getattr(qq_ws,'ready',False):
		def _route_qq_ws(event:dict)->None:
			try:
				msg=gw.handle_inbound(event,'qq_official');text=extract_text(msg);answer=_agent_reply(text,f"qqw:{msg.user_id}")if text else'（没听清/没识别到内容）';payload=msg.payload if isinstance(msg.payload,dict)else{};payload['text']=answer;payload.setdefault('scope','users');ok,reason=gw.send_outbound(MultimodalMessage(user_id=msg.user_id,platform='qq_official',modality='text',payload=payload,ts=time.time(),from_reply=True))
				if not ok:print(f"[qq-official] 回复发送失败：{reason}",flush=True)
			except Exception as exc:print(f"[qq-official] 事件处理失败：{exc}",flush=True)
		qq_ws.set_event_handler(_route_qq_ws);qq_ws.enabled=True
	def _route_wx(raw_msgs:list[dict])->None:
		for item in raw_msgs:
			try:
				msg=gw.handle_inbound(item,'wechat_ilink')
				if isinstance(msg.payload,dict):
					tok=str(msg.payload.get('context_token')or'')
					if tok:wx_ctx[msg.user_id]=tok;_wx_ctx_persist()
				if msg.modality=='image'and isinstance(msg.payload,dict):answer=_media_answer([msg.payload],'image',f"wx:{msg.user_id}")
				elif msg.modality=='voice'and isinstance(msg.payload,dict):
					heard=extract_text(msg)
					if not heard or heard.startswith('（语音'):answer='这条语音平台没给转写结果，我没听清，麻烦再说一次或打字发我。'
					else:
						answer=_agent_reply(heard,f"wx:{msg.user_id}")
						if os.environ.get('TANGRAM_WX_VOICE','1')=='1':
							try:
								from im.brain import synth_speech;import subprocess as _sp;wav=_private_tmp_path('.wav');mp3=wav[:-4]+'.mp3'
								if synth_speech(heard and answer[:200]or'你好',wav):
									_sp.run(['ffmpeg','-loglevel','error','-y','-i',wav,'-codec:a','libmp3lame','-qscale:a','6',mp3],check=True,timeout=60);ctx=wx_ctx.get(msg.user_id,'');wx_adp=gw.adapters.get('wechat_ilink')
									if wx_adp is not None and Path(mp3).is_file():wx_adp.send_file(msg.user_id,mp3,caption='Tangram语音回复',context_token=ctx)
							except Exception as exc:print(f"[wx] 语音文件回传失败：{exc}",flush=True)
				else:text=extract_text(msg);answer=_bridge_reply(text,f"wx:{msg.user_id}",msg.user_id,'wechat')or _agent_reply(text,f"wx:{msg.user_id}")if text else'（这条消息里没有我能解析的文本/图片内容）'
				payload:Any=answer;ctx=msg.payload.get('context_token','')if isinstance(msg.payload,dict)else''
				if ctx:payload={'text':str(payload),'context_token':ctx}
				gw.send_outbound(MultimodalMessage(user_id=msg.user_id,platform='wechat_ilink',modality='text',payload=payload,ts=time.time(),from_reply=True))
			except Exception as exc:print(f"[wx] 处理失败：{exc}",flush=True)
	wx_login['route']=_route_wx
	if wx.has_token:_start_wechat_loop(wx,_route_wx)
	return gw
def serve(port:int=50432,onebot_base:str='',token:str='',bind:str='0.0.0.0')->int:
	backend=str(_ROOT/'backend')
	if backend not in sys.path:sys.path.insert(0,backend)
	_wx_ctx_restore();gw=build_gateway(onebot_base,token);gw.start()
	def _warm():
		try:AGENT._ensure();print('[warm] 聊天模型就绪',flush=True)
		except Exception as e:print(f"[warm] 聊天预热失败：{e}",flush=True)
		try:
			if os.environ.get('TANGRAM_ASR_WARM','1')=='1':module_asr();print('[warm] 语音转写就绪',flush=True)
		except Exception as e:print(f"[warm] ASR 预热失败：{e}",flush=True)
	threading.Thread(target=_warm,daemon=True,name='warmup').start();Handler.gateway=gw;Handler.server_base=onebot_base
	class _Server(ThreadingHTTPServer):daemon_threads=True;allow_reuse_address=True
	httpd=_Server((bind,port),Handler);from im.discovery import DiscoveryServer;discovery=DiscoveryServer(http_port=port);discovery_ok=discovery.start()
	if bind not in('127.0.0.1','::1','localhost')and not os.environ.get('TANGRAM_WEBHOOK_SECRET',''):print('[security] 警告：网关监听非回环地址且未配置 TANGRAM_WEBHOOK_SECRET；非回环 webhook 已被拒绝，但状态/扫码/凭据下发接口仍对局域网开放。请仅在可信内网使用，或配置共享密钥 + 反向代理鉴权。',flush=True)
	print(f"[im-gateway] http://{bind}:{port}  面板 / 扫码 / AGP 就绪；OneBot={onebot_base}  agent={AGENT.mode}  局域网发现={'开'if discovery_ok else'关'}",flush=True)
	try:httpd.serve_forever()
	except KeyboardInterrupt:discovery.stop();gw.stop();httpd.shutdown()
	return 0
def main()->int:ap=argparse.ArgumentParser(description='Tangram IM 网关服务');ap.add_argument('--port',type=int,default=50432);ap.add_argument('--bind',default=os.environ.get('TANGRAM_BIND','0.0.0.0'));ap.add_argument('--onebot',default=os.environ.get('NAPCAT_HTTP','http://127.0.0.1:3000'));ap.add_argument('--napcat-token',default=os.environ.get('NAPCAT_TOKEN',''));args=ap.parse_args();return serve(args.port,args.onebot,args.napcat_token,args.bind)
if __name__=='__main__':raise SystemExit(main())
