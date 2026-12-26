from __future__ import annotations;import hashlib;import hmac;import threading;import time;from typing import Any,Optional;from..gateway import Adapter,MultimodalMessage;from..util import NetClient,now_ts;_MAX_SIGNATURE_SKEW=3e2;_SEEN_NONCES:dict[str,float]={};_SEEN_NONCES_LOCK=threading.Lock()
class WeChatOfficialAdapter(Adapter):
	name='wechat_official';enabled=True
	def __init__(self,server_base:str='',app_secret:str='')->None:self.server_base=server_base;self._app_secret=app_secret;self._net=NetClient(base_url=server_base)
	def connect(self,account:Any=None)->None:
		if isinstance(account,dict):
			if account.get('server_base'):self.server_base=str(account['server_base']);self._net.base_url=self.server_base
			if account.get('app_secret'):self._app_secret=str(account['app_secret'])
		if not self._app_secret:raise RuntimeError('wechat_official 未配置 app_secret：无法验签，拒绝伪装已连接')
		if not self.server_base:raise RuntimeError('wechat_official 未配置服务端验签代理 server_base')
		resp,why=self._net.get_json('/api/im/wechat/health')
		if resp is None and why.startswith(('network-error','network-degraded')):raise RuntimeError(f"wechat-official-connect-failed:{why}")
	def verify_message_signature(self,signature:str,timestamp:str,nonce:str,body:str='')->bool:
		if not self._app_secret or not signature or not nonce or not timestamp:return False
		try:skew=abs(time.time()-float(timestamp))
		except(TypeError,ValueError):return False
		if skew>_MAX_SIGNATURE_SKEW:return False
		parts=sorted([self._app_secret,str(timestamp),str(nonce)]);material=''.join(parts)+str(body);digest=hmac.new(self._app_secret.encode('utf-8'),material.encode('utf-8'),hashlib.sha256).hexdigest()
		if not hmac.compare_digest(digest,str(signature)):return False
		now=time.time()
		with _SEEN_NONCES_LOCK:
			for(k,ts)in list(_SEEN_NONCES.items()):
				if now-ts>_MAX_SIGNATURE_SKEW*2:_SEEN_NONCES.pop(k,None)
			if str(nonce)in _SEEN_NONCES:return False
			_SEEN_NONCES[str(nonce)]=now
		return True
	def verify_code(self,code:str)->tuple[Optional[str],str]:
		ts=str(int(time.time()));nonce=hashlib.sha256((code+ts).encode()).hexdigest()[:16];signature=hmac.new(self._app_secret.encode('utf-8'),f"{code}{ts}{nonce}".encode('utf-8'),hashlib.sha256).hexdigest();body,status=self._net.post_json('/api/im/wechat/code2openid',{'code':code,'timestamp':ts,'nonce':nonce,'signature':signature})
		if status!='ok'or not body:return None,status
		return body.get('openid'),'ok'
	def parse_inbound(self,raw:dict[str,Any])->MultimodalMessage:
		user_id=str(raw.get('FromUserName',''));msg_type=str(raw.get('MsgType','text')).lower()
		if msg_type=='image':modality='image';payload={'media_id':raw.get('MediaId',''),'url':raw.get('PicUrl','')}
		elif msg_type=='voice':modality='voice';payload={'media_id':raw.get('MediaId',''),'recognition':raw.get('Recognition','')}
		else:modality='text';payload=str(raw.get('Content',''))
		ts=float(raw.get('CreateTime',now_ts()));return MultimodalMessage(user_id=user_id,platform=self.name,modality=modality,payload=payload,ts=ts,message_id=str(raw.get('MsgId','')))
	def send_outbound(self,msg:MultimodalMessage)->None:
		if msg.modality=='text':self._server_send_text(msg.user_id,str(msg.payload))
		elif msg.modality=='image':media=msg.payload if isinstance(msg.payload,dict)else{};self._server_send_image(msg.user_id,media.get('media_id',''),media.get('url',''))
		else:raise ValueError(f"unsupported modality: {msg.modality}")
	def _server_send_text(self,openid:str,text:str)->None:
		resp,why=self._net.post_json('/api/im/wechat/send_text',{'openid':openid,'text':text})
		if resp is None:raise RuntimeError(f"wechat-official-send-failed:{why}")
	def _server_send_image(self,openid:str,media_id:str,url:str)->None:
		resp,why=self._net.post_json('/api/im/wechat/send_image',{'openid':openid,'media_id':media_id,'url':url})
		if resp is None:raise RuntimeError(f"wechat-official-send-image-failed:{why}")
