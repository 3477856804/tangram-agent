from __future__ import annotations;import time;from collections import defaultdict;from dataclasses import dataclass,field;from typing import Optional,Tuple;from..util import now_ts;Decision=Tuple[bool,str]
@dataclass
class _TokenBucket:tokens:float;last:float=field(default_factory=now_ts)
class RiskGuard:
	def __init__(self,rate_per_user:float=1.,burst:float=2e1,failure_threshold:int=5,global_rate:float=5e1,global_burst:float=2e2)->None:self.rate_per_user=rate_per_user;self.burst=burst;self.failure_threshold=failure_threshold;self.global_rate=global_rate;self.global_burst=global_burst;(self._buckets):dict[str,_TokenBucket]=defaultdict(lambda:_TokenBucket(tokens=self.burst));(self._global_bucket):_TokenBucket=_TokenBucket(tokens=self.global_burst);(self.user_whitelist):set[str]=set();(self.dnd_until):float=.0;(self.dnd_window):Optional[Tuple[int,int]]=None;(self.dnd_weekly):dict[int,Tuple[int,int]]={};(self.circuit_open):bool=False;(self._failures):dict[str,int]=defaultdict(int);(self.auto_reset_after):float=.0;(self._circuit_open_at):float=.0;(self.decisions):list[dict]=[]
	def add_whitelist(self,user_id:str)->None:self.user_whitelist.add(user_id)
	def remove_whitelist(self,user_id:str)->None:self.user_whitelist.discard(user_id)
	def set_dnd(self,seconds:float)->None:self.dnd_until=now_ts()+seconds
	def set_dnd_window(self,start_hour:int,end_hour:int)->None:self.dnd_window=start_hour,end_hour
	def set_dnd_weekly(self,weekday:int,start_hour:int,end_hour:int)->None:self.dnd_weekly[weekday]=start_hour,end_hour
	def _in_dnd(self)->bool:
		if now_ts()<self.dnd_until:return True
		if self.dnd_window is not None:
			sh,eh=self.dnd_window;cur=time.localtime().tm_hour
			if sh<=eh:
				if sh<=cur<eh:return True
			elif cur>=sh or cur<eh:return True
		if self.dnd_weekly:
			wd=time.localtime().tm_wday
			if wd in self.dnd_weekly:
				sh,eh=self.dnd_weekly[wd];cur=time.localtime().tm_hour
				if sh<=eh:
					if sh<=cur<eh:return True
				elif cur>=sh or cur<eh:return True
		return False
	def set_global_rate(self,rate:float,burst:float|None=None)->None:
		self.global_rate=max(.0,float(rate))
		if burst is not None:self.global_burst=max(1.,float(burst));self._global_bucket.tokens=min(self._global_bucket.tokens,self.global_burst)
	def _consume_global(self)->bool:
		bucket=self._global_bucket;now=now_ts();bucket.tokens=min(self.global_burst,bucket.tokens+(now-bucket.last)*self.global_rate);bucket.last=now
		if bucket.tokens>=1.:bucket.tokens-=1.;return True
		return False
	def _maybe_auto_reset_circuit(self)->None:
		if self.circuit_open and self.auto_reset_after>0 and now_ts()-self._circuit_open_at>=self.auto_reset_after:self.reset_circuit()
	def _audit(self,user_id:str,allow:bool,reason:str)->None:
		self.decisions.append({'user_id':user_id,'allow':allow,'reason':reason,'ts':now_ts()})
		if len(self.decisions)>256:self.decisions=self.decisions[-256:]
	def _consume(self,user_id:str)->bool:
		if user_id in self.user_whitelist:return True
		bucket=self._buckets[user_id];now=now_ts();bucket.tokens=min(self.burst,bucket.tokens+(now-bucket.last)*self.rate_per_user);bucket.last=now
		if bucket.tokens>=1.:bucket.tokens-=1.;return True
		return False
	def on_failure(self,adapter:str)->None:
		self._failures[adapter]+=1
		if self._failures[adapter]>=self.failure_threshold:self.circuit_open=True;self._circuit_open_at=now_ts()
	def reset_circuit(self,adapter:Optional[str]=None)->None:
		self.circuit_open=False;self._circuit_open_at=.0
		if adapter is None:self._failures.clear()
		else:self._failures.pop(adapter,None)
	def pre_send(self,msg)->Decision:
		self._maybe_auto_reset_circuit()
		if self.circuit_open:self._audit(self._uid(msg),False,'circuit-open');return False,'circuit-open'
		if self._in_dnd():self._audit(self._uid(msg),False,'do-not-disturb');return False,'do-not-disturb'
		user_id=self._uid(msg)
		if msg is None or user_id is None:self._audit('',False,'empty-message');return False,'empty-message'
		if not self._consume_global():self._audit(user_id,False,'global-rate-limited');return False,'global-rate-limited'
		if not self._consume(user_id):self._audit(user_id,False,'rate-limited');return False,'rate-limited'
		self._audit(user_id,True,'ok');return True,'ok'
	@staticmethod
	def _uid(msg)->str:return str(getattr(msg,'user_id',None)or'')
	def allow(self,adapter:str,msg)->bool:return self.pre_send(msg)[0]
