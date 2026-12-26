from __future__ import annotations;import json;import os;import socket;import threading;import time;from pathlib import Path;DISCOVERY_PORT=int(os.environ.get('TANGRAM_DISCOVERY_PORT','50433'));_MAGIC='TANGRAM_DISCOVER';_RESP_PREFIX='TANGRAM_GW|';_BROADCAST='255.255.255.255'
def product_version()->str:
	p=Path(__file__).resolve().parent.parent/'VERSION'
	try:return p.read_text(encoding='utf-8').strip()or'0.0.11'
	except OSError:return'0.0.11'
def _interfaces()->list[str]:
	hosts:set[str]=set()
	try:
		for info in socket.getaddrinfo(socket.gethostname(),None,socket.AF_INET):
			ip=info[4][0]
			if not ip.startswith('127.'):hosts.add(ip)
	except OSError:pass
	try:s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.connect(('8.8.8.8',80));hosts.add(s.getsockname()[0]);s.close()
	except OSError:pass
	return sorted(hosts)
class DiscoveryServer:
	def __init__(self,http_port:int,version:str='')->None:self.http_port=http_port;self.version=version or product_version();(self._sock):socket.socket|None=None;(self._thread):threading.Thread|None=None
	def start(self)->bool:
		if os.environ.get('TANGRAM_DISCOVERY','1')=='0':return False
		try:sock=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);sock.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);sock.setsockopt(socket.SOL_SOCKET,socket.SO_BROADCAST,1);sock.bind(('0.0.0.0',DISCOVERY_PORT));sock.settimeout(1.)
		except OSError:return False
		self._sock=sock;self._thread=threading.Thread(target=self._loop,daemon=True,name='gw-discovery');self._thread.start();return True
	def _loop(self)->None:
		assert self._sock is not None
		while True:
			try:data,addr=self._sock.recvfrom(256)
			except socket.timeout:continue
			except OSError:return
			if data.decode('utf-8','replace').strip()!=_MAGIC:continue
			payload=f"{_RESP_PREFIX}{self.version}|{self.http_port}"
			try:self._sock.sendto(payload.encode('utf-8'),addr)
			except OSError:continue
	def stop(self)->None:
		if self._sock is not None:
			try:self._sock.close()
			except OSError:pass
			self._sock=None
def discover(timeout:float=2.5)->dict|None:
	try:sock=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);sock.setsockopt(socket.SOL_SOCKET,socket.SO_BROADCAST,1);sock.settimeout(.4)
	except OSError:return None
	try:sock.sendto(_MAGIC.encode('utf-8'),(_BROADCAST,DISCOVERY_PORT))
	except OSError:
		try:sock.sendto(_MAGIC.encode('utf-8'),('127.0.0.1',DISCOVERY_PORT))
		except OSError:return None
	deadline=time.monotonic()+timeout
	try:
		while time.monotonic()<deadline:
			try:data,addr=sock.recvfrom(256)
			except socket.timeout:continue
			except OSError:break
			text=data.decode('utf-8','replace').strip()
			if not text.startswith(_RESP_PREFIX):continue
			parts=text[len(_RESP_PREFIX):].split('|')
			if len(parts)<2:continue
			version,port_s=parts[0],parts[1]
			try:port=int(port_s)
			except ValueError:continue
			return{'url':f"http://{addr[0]}:{port}",'version':version}
	finally:sock.close()
	return None
def self_check()->dict:
	srv=DiscoveryServer(http_port=50432)
	if not srv.start():return{'ok':False,'reason':'端口占用或 TANGRAM_DISCOVERY=0'}
	try:found=discover(timeout=2.)
	finally:srv.stop()
	return{'ok':found is not None,'found':found,'local_ips':_interfaces()}
if __name__=='__main__':print(json.dumps(self_check(),ensure_ascii=False))
