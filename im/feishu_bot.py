from __future__ import annotations;import json;import os;import threading;import time;from pathlib import Path;from typing import Any,Callable,Optional;_DATA_DIR=Path(os.environ.get('TANGRAM_DATA',str(Path.home()/'.tangram')));_CRED_PATH=_DATA_DIR/'feishu_bot.json';_MIN_VERSION='1.5.5';OPEN_API_BASE=os.environ.get('TANGRAM_FEISHU_BASE','https://open.feishu.cn')
def sdk_available()->tuple[bool,str]:
	try:
		import importlib.metadata;import importlib.util
		if importlib.util.find_spec('lark_oapi')is None:return False,f"飞书接入需要 lark-oapi>={_MIN_VERSION}，当前未安装。请运行：python -m pip install 'lark-oapi>="+_MIN_VERSION+"'"
		version=importlib.metadata.version('lark-oapi')
		def _vt(v:str)->tuple[int,...]:
			out:list[int]=[]
			for p in str(v).split('.')[:3]:
				try:out.append(int(p))
				except ValueError:out.append(0)
			return tuple(out)or(0,)
		if _vt(version)<_vt(_MIN_VERSION):return False,f"lark-oapi 版本过低（{version}），需 >={_MIN_VERSION}，请运行：python -m pip install -U lark-oapi"
		return True,f"lark-oapi {version}"
	except Exception as exc:return False,f"飞书 SDK 探测失败：{exc}"
def load_credentials()->Optional[dict[str,str]]:
	try:
		data=json.loads(_CRED_PATH.read_text(encoding='utf-8'))
		if data.get('client_id')and data.get('client_secret'):return{'client_id':data['client_id'],'client_secret':data['client_secret']}
	except(OSError,ValueError,AttributeError):pass
	return None
def _save_credentials(client_id:str,client_secret:str)->None:
	_DATA_DIR.mkdir(parents=True,exist_ok=True);_CRED_PATH.write_text(json.dumps({'client_id':client_id,'client_secret':client_secret},ensure_ascii=False,indent=2),encoding='utf-8')
	try:os.chmod(_CRED_PATH,384)
	except OSError:pass
def clear_credentials()->bool:
	try:_CRED_PATH.unlink(missing_ok=True);return True
	except OSError:return False
def _http_json(method:str,url:str,body:Optional[dict]=None,headers:Optional[dict]=None,timeout:float=15.)->tuple[int,dict]:
	import urllib.error;import urllib.request;data=json.dumps(body).encode('utf-8')if body is not None else None;hdrs={'Accept':'application/json','Content-Type':'application/json'}
	if headers:hdrs.update(headers)
	req=urllib.request.Request(url,data=data,headers=hdrs,method=method)
	try:
		with urllib.request.urlopen(req,timeout=timeout)as resp:raw=resp.read().decode('utf-8','replace');code=resp.status
	except urllib.error.HTTPError as exc:raw=exc.read().decode('utf-8','replace');code=exc.code
	try:
		parsed=json.loads(raw)
		if not isinstance(parsed,dict):parsed={'data':parsed}
	except ValueError:parsed={'message':raw[:200]}
	return code,parsed
def fetch_tenant_token(client_id:str,client_secret:str,timeout:float=15.)->str:
	code,body=_http_json('POST',f"{OPEN_API_BASE}/open-apis/auth/v3/tenant_access_token/internal",{'app_id':client_id,'app_secret':client_secret},timeout=timeout);token=str(body.get('tenant_access_token')or'')
	if body.get('code')!=0 or not token:raise RuntimeError(f"feishu-token-failed:http={code}:code={body.get('code')}:{body.get('msg',body.get('message',''))}")
	return token
def send_text(receive_id:str,text:str,receive_id_type:str='open_id',timeout:float=15.)->str:
	if not receive_id or not receive_id.strip():raise ValueError('feishu-send: 缺少接收方（open_id / chat_id）')
	if not text or not text.strip():raise ValueError('feishu-send: 消息内容为空')
	cred=load_credentials()
	if cred is None:raise RuntimeError('feishu-send: 尚未完成飞书扫码登录（无凭据，不伪造发送）')
	token=fetch_tenant_token(cred['client_id'],cred['client_secret'],timeout=timeout);code,body=_http_json('POST',f"{OPEN_API_BASE}/open-apis/im/v1/messages?receive_id_type={receive_id_type}",{'receive_id':receive_id,'msg_type':'text','content':json.dumps({'text':text},ensure_ascii=False)},headers={'Authorization':f"Bearer {token}"},timeout=timeout)
	if body.get('code')==0:data=body.get('data')or{};return str(data.get('message_id')or'')
	raise RuntimeError(f"feishu-send-failed:http={code}:code={body.get('code')}:{body.get('msg',body.get('message',''))}")
class FeishuBotSession:
	_APP_PRESET={'name':'TGA {user} 的助手','desc':'由 Tangram Agent 扫码创建，权限与事件已自动预置'};_ADDONS={'scopes':{'tenant':['im:message:send_as_bot','im:message:readonly','im:message.p2p_msg:readonly','im:message.group_at_msg:readonly','im:resource','application:bot.basic_info:read']},'events':{'items':{'tenant':['im.message.receive_v1']}},'callbacks':{'items':['card.action.trigger']}}
	def __init__(self,on_connected:Optional[Callable[[dict[str,str]],None]]=None)->None:self._lock=threading.Lock();self.state='idle';self.qr_url='';self.expire_in=0;self.error='';(self._thread):Optional[threading.Thread]=None;self._on_connected=on_connected
	def snapshot(self)->dict[str,Any]:
		with self._lock:return{'ok':True,'status':{'idle':'waiting','waiting_scan':'waiting','scanned':'scanned','logged_in':'confirmed','expired':'expired','error':'error'}.get(self.state,'waiting'),'login_state':self.state,'qr_url':self.qr_url,'expire_in':self.expire_in,'error':self.error,'logged_in':self.state=='logged_in'}
	def begin(self)->dict[str,Any]:
		ok,msg=sdk_available()
		if not ok:
			with self._lock:self.state,self.error='error',msg
			return{'ok':False,'reason':msg,'hint':msg}
		cred=load_credentials()
		if cred is not None:
			with self._lock:self.state,self.error='logged_in',''
			self._connect_long_lived(cred);return{'ok':True,'already_logged_in':True}
		with self._lock:
			if self._thread is not None and self._thread.is_alive():return self.snapshot()
			self.state,self.error,self.qr_url='waiting_scan','','';self._thread=threading.Thread(target=self._register,daemon=True,name='feishu-register');self._thread.start()
		deadline=time.monotonic()+8
		while time.monotonic()<deadline:
			with self._lock:
				if self.qr_url or self.state=='error':return self.snapshot()
			time.sleep(.1)
		return self.snapshot()
	def send_text(self,receive_id:str,text:str,receive_id_type:str='open_id',timeout:float=15.)->str:return send_text(receive_id,text,receive_id_type=receive_id_type,timeout=timeout)
	def _register(self)->None:
		try:
			import lark_oapi as lark
			def on_qr(info:dict)->None:
				with self._lock:self.qr_url=str(info.get('url',''));self.expire_in=int(info.get('expire_in',0)or 0);self.state='waiting_scan'
			def on_status(info:dict)->None:
				s=str(info.get('status',''))
				with self._lock:
					if s=='scanned':self.state='scanned'
			result=lark.register_app(on_qr_code=on_qr,on_status_change=on_status,source='tangram-gateway',app_preset=self._APP_PRESET,addons=self._ADDONS);cid=str(result.get('client_id',''));sec=str(result.get('client_secret',''))
			if not cid or not sec:raise RuntimeError('飞书未返回完整 App ID / App Secret')
			_save_credentials(cid,sec)
			with self._lock:self.state,self.error='logged_in',''
			self._connect_long_lived({'client_id':cid,'client_secret':sec})
		except Exception as exc:
			with self._lock:self.state='error';self.error=str(exc)[:300];self._thread=None
	def _connect_long_lived(self,cred:dict[str,str])->None:
		if self._on_connected is not None:
			try:self._on_connected(cred)
			except Exception:pass
def self_check()->dict:ok,msg=sdk_available();session=FeishuBotSession();snap=session.snapshot();saved=load_credentials();return{'sdk_available':ok,'sdk_message':msg,'initial_state':snap['status'],'no_fake_qr':snap['qr_url']=='','credentials_present':saved is not None,'cred_path':str(_CRED_PATH)}
if __name__=='__main__':print(json.dumps(self_check(),ensure_ascii=False))
