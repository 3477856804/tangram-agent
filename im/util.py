from __future__ import annotations;import json;import time;from typing import Any,Optional
class NetClient:
	def __init__(self,base_url:str='',timeout:float=8.)->None:self.base_url=base_url;self.timeout=timeout;self.enabled=True;(self._lib):Optional[tuple[Any,Any]]=None
	def _ensure(self)->Optional[tuple[Any,Any]]:
		if self._lib is not None:return self._lib
		try:import urllib.request as req;import urllib.error as err;self._lib=req,err
		except Exception:self.enabled=False;self._lib=None
		return self._lib
	def post_json(self,path:str,payload:dict[str,Any],headers:Optional[dict[str,str]]=None)->tuple[Optional[Any],str]:
		lib=self._ensure()
		if lib is None or not self.enabled:return None,'network-degraded'
		req_mod,err_mod=lib
		try:
			url=path if path.startswith('http')else self.base_url.rstrip('/')+'/'+path.lstrip('/');data=json.dumps(payload).encode('utf-8');hdrs={'Content-Type':'application/json','Accept':'application/json'}
			if headers:hdrs.update(headers)
			request=req_mod.Request(url,data=data,headers=hdrs,method='POST')
			with req_mod.urlopen(request,timeout=self.timeout)as resp:body=resp.read().decode('utf-8','replace')
			return json.loads(body),'ok'
		except err_mod.HTTPError as exc:return None,f"http-error:{exc.code}"
		except Exception as exc:return None,f"network-error:{type(exc).__name__}"
	def get_json(self,path:str,params:Optional[dict[str,str]]=None,headers:Optional[dict[str,str]]=None)->tuple[Optional[Any],str]:
		import urllib.parse as up;lib=self._ensure()
		if lib is None or not self.enabled:return None,'network-degraded'
		req_mod,err_mod=lib
		try:
			url=path if path.startswith('http')else self.base_url.rstrip('/')+'/'+path.lstrip('/')
			if params:url=url+'?'+up.urlencode(params)
			hdrs={'Accept':'application/json'}
			if headers:hdrs.update(headers)
			request=req_mod.Request(url,headers=hdrs,method='GET')
			with req_mod.urlopen(request,timeout=self.timeout)as resp:body=resp.read().decode('utf-8','replace')
			return json.loads(body),'ok'
		except err_mod.HTTPError as exc:return None,f"http-error:{exc.code}"
		except Exception as exc:return None,f"network-error:{type(exc).__name__}"
def now_ts()->float:return time.time()
