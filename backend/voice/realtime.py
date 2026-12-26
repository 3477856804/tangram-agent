from __future__ import annotations;import heapq;import io;import queue;import re;import threading;import time;import wave;from collections import deque;from dataclasses import dataclass;from typing import Any,Callable,Iterable,Optional;import numpy as np
@dataclass
class VadConfig:sample_rate:int=16000;frame_ms:int=20;start_secs:float=.12;stop_secs:float=.45;min_rms:float=.012;noise_ratio:float=2.5;pre_roll_ms:int=320;barge_in_ratio:float=3.2;barge_in_secs:float=.24;min_utterance_secs:float=.12
class VadStream:
	def __init__(self,cfg:VadConfig|None=None)->None:self.cfg=cfg or VadConfig();self.frame_n=max(1,int(self.cfg.sample_rate*self.cfg.frame_ms/1000));pre_n=max(1,int(self.cfg.pre_roll_ms/self.cfg.frame_ms));(self.pre):deque[bytes]=deque(maxlen=pre_n);self.buf=bytearray();self.active=False;self.utt=bytearray();self.speaking_s=.0;self.silent_s=.0;self.voiced_total=.0;self.barged=False;self.started_emitted=False;self.noise_floor=.003
	def feed(self,pcm:bytes,bot_speaking:bool=False)->list[tuple[str,bytes]]:
		events:list[tuple[str,bytes]]=[];self.buf.extend(pcm);step=self.frame_n*2;dt=self.cfg.frame_ms/1e3
		while len(self.buf)>=step:
			frame=bytes(self.buf[:step]);del self.buf[:step];s=np.frombuffer(frame,dtype=np.int16).astype(np.float32)/32768.;rms=float(np.sqrt(np.mean(s*s)+1e-12));zcr=float(np.count_nonzero(np.diff(np.signbit(s))))/max(1,len(s));boost=bot_speaking and not self.active;ratio=self.cfg.barge_in_ratio if boost else self.cfg.noise_ratio;floor_rms=self.cfg.min_rms*(1.6 if boost else 1.);voiced=rms>=max(floor_rms,self.noise_floor*ratio)and .006<=zcr<=.45
			if not voiced and not self.active:nf=min(rms,self.noise_floor*3.);self.noise_floor=max(.0004,min(.06,.94*self.noise_floor+.06*nf))
			if voiced:
				self.speaking_s+=dt;self.silent_s=.0
				if not self.active:self.active=True;self.utt=bytearray(b''.join(self.pre));self.utt.extend(frame);self.voiced_total=dt;self.barged=False;self.started_emitted=False
				else:self.utt.extend(frame);self.voiced_total+=dt
				if self.active and not self.started_emitted and self.voiced_total>=self.cfg.start_secs:self.started_emitted=True;events.append(('start',bytes(self.utt)))
				if bot_speaking and not self.barged and self.speaking_s>=self.cfg.barge_in_secs:self.barged=True;events.append(('barge_in',b''))
			else:
				self.speaking_s=.0
				if self.active:
					self.utt.extend(frame);self.silent_s+=dt
					if self.silent_s>=self.cfg.stop_secs:utt=bytes(self.utt);enough=self.voiced_total>=self.cfg.min_utterance_secs;self.active=False;self.utt.clear();self.silent_s=.0;self.voiced_total=.0;self.pre.clear();self.started_emitted=False;events.append(('end'if enough else'drop',utt if enough else b''))
				else:self.pre.append(frame)
		return events
class InterruptFrame:
	def __init__(self,reason:str='barge_in')->None:self.reason=reason
class ControlFrame:
	def __init__(self,kind:str,data:Any=None)->None:self.kind=kind;self.data=data
class DataFrame:
	def __init__(self,payload:Any)->None:self.payload=payload
class PriorityFrameQueue:
	START_PRIORITY=1;SYSTEM_PRIORITY=10;DEFAULT_PRIORITY=20
	def __init__(self)->None:(self._q):list[tuple[int,int,Any]]=[];self._counter=0;self._lock=threading.Lock()
	def put(self,frame:Any)->None:
		if isinstance(frame,InterruptFrame):prio=self.START_PRIORITY
		elif isinstance(frame,(ControlFrame,))or not isinstance(frame,DataFrame):prio=self.SYSTEM_PRIORITY
		else:prio=self.DEFAULT_PRIORITY
		with self._lock:self._counter+=1;heapq.heappush(self._q,(prio,self._counter,frame))
	def get(self,timeout:float|None=None)->Any:
		deadline=None if timeout is None else time.monotonic()+timeout
		while True:
			with self._lock:
				if self._q:return heapq.heappop(self._q)[2]
			if deadline is not None:
				remaining=deadline-time.monotonic()
				if remaining<=0:raise queue.Empty
				time.sleep(min(.005,remaining))
			else:time.sleep(.002)
	def drain_data(self)->int:
		with self._lock:keep=[(p,c,f)for(p,c,f)in self._q if p<self.DEFAULT_PRIORITY];dropped=len(self._q)-len(keep);self._q=keep;heapq.heapify(self._q);return dropped
	def qsize(self)->int:
		with self._lock:return len(self._q)
_BACKCHANNELS=frozenset({'嗯','嗯嗯','啊','哦','噢','呃','嗯哼','对','对的','好','好的','是','是的','唔','诶','hmm','ok'})
def is_backchannel(text:str)->bool:t=re.sub('[\\s，。！？、,.!?~～—…\\-]+','',text or'').lower();return not t or t in _BACKCHANNELS
def clean_for_speech(text:str)->str:s=re.sub('```[\\s\\S]*?```','代码部分请看屏幕。',text or'');s=re.sub('https?://\\S+','链接',s);s=re.sub('(?m)^\\s*\\d+[.、)]\\s*','',s);s=re.sub('[`\\*_#~>|]','',s);s=re.sub('[\\U0001F300-\\U0001FAFF\\u2600-\\u27BF]','',s);s=re.sub('[ \\t]+',' ',s);s=re.sub('\\s*\\n\\s*','，',s);s=re.sub('[，,]{2,}','，',s);s=re.sub('[。]{2,}','。',s);return s.strip()
class SentenceSplitter:
	def __init__(self,min_soft:int=14)->None:self.buf='';self.min_soft=min_soft
	def feed(self,delta:str)->list[str]:
		self.buf+=delta or'';out:list[str]=[]
		while self.buf:
			end=self._boundary(force=False)
			if end<0:break
			piece=clean_for_speech(self.buf[:end+1]);self.buf=self.buf[end+1:]
			if piece:out.append(piece)
		return out
	def flush(self)->list[str]:piece=clean_for_speech(self.buf);self.buf='';return[piece]if piece else[]
	def _boundary(self,force:bool)->int:
		s=self.buf;hard=-1;soft=-1
		for(i,ch)in enumerate(s):
			if hard<0 and ch in'。！？!?；;\n'and i>=3:hard=i
			if soft<0 and i>=self.min_soft and ch in'，,':soft=i
			if hard>=0 and soft>=0:break
		pick=-1
		if hard>=0:pick=soft if 0<=soft<hard-6 else hard
		else:pick=soft
		if pick<0 and force and s.strip():return len(s)-1
		return pick
def pcm16_to_wav(pcm:bytes,sample_rate:int=16000)->bytes:
	buf=io.BytesIO()
	with wave.open(buf,'wb')as w:w.setnchannels(1);w.setsampwidth(2);w.setframerate(sample_rate);w.writeframes(pcm)
	return buf.getvalue()
def default_asr(pcm:bytes)->str:from voice.asr import transcribe_audio;return transcribe_audio(pcm16_to_wav(pcm))
class EdgeTtsStreamSession:
	def __init__(self)->None:self._ws=None;self._lock=threading.RLock();self._send_lock=threading.Lock();(self._turns):dict[str,queue.Queue]={}
	def _connect(self):import uuid;from websockets.sync.client import connect;from edge_tts.drm import DRM;from edge_tts.constants import WSS_URL,SEC_MS_GEC_VERSION,WSS_HEADERS;url=f"{WSS_URL}&ConnectionId={uuid.uuid4().hex}&Sec-MS-GEC={DRM.generate_sec_ms_gec()}&Sec-MS-GEC-Version={SEC_MS_GEC_VERSION}";headers=DRM.headers_with_muid(WSS_HEADERS);headers.pop('Sec-WebSocket-Version',None);headers.pop('Accept-Encoding',None);ws=connect(url,additional_headers=headers,user_agent_header=None,open_timeout=10,max_size=32*1024*1024);from edge_tts.communicate import date_to_string;ts=date_to_string();ws.send(f'''X-Timestamp:{ts}\r
Content-Type:application/json; charset=utf-8\r
Path:speech.config\r
\r
{{"context":{{"synthesis":{{"audio":{{"metadataoptions":{{"sentenceBoundaryEnabled":"true","wordBoundaryEnabled":"false"}},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}}}}}\r
''');self._ws=ws;threading.Thread(target=self._reader,args=(ws,),daemon=True).start();return ws
	def _ensure(self):
		with self._lock:
			if self._ws is None:self._connect()
			return self._ws
	@staticmethod
	def _rid_of(header:str)->Optional[str]:
		for line in header.split('\r\n'):
			k,_,v=line.partition(':')
			if k.strip().lower()=='x-requestid'and v.strip():return v.strip().upper()
		return None
	def _reader(self,ws)->None:
		try:
			for msg in ws:
				if isinstance(msg,str):
					if'Path:turn.end'in msg:
						rid=self._rid_of(msg)
						with self._lock:q=self._turns.get(rid or'')
						if q is not None:q.put(None)
				elif isinstance(msg,(bytes,bytearray))and len(msg)>2:
					raw=bytes(msg);hl=raw[0]<<8|raw[1]
					if len(raw)<=2+hl:continue
					header=raw[2:2+hl].decode('utf-8',errors='replace')
					if'Path:audio'in header and'Path:audio.metadata'not in header:
						rid=self._rid_of(header)
						with self._lock:q=self._turns.get(rid or'')
						if q is not None:q.put(raw[2+hl:])
		except Exception:pass
		finally:
			with self._lock:
				if self._ws is ws:self._ws=None
				pending=list(self._turns.values());self._turns.clear()
			for q in pending:q.put(None)
	def synthesize(self,text:str,voice:str,rate:str='+4%',pitch:str='+0Hz',timeout:float=2e1)->bytes:
		import uuid;from xml.sax.saxutils import escape;from edge_tts.communicate import date_to_string;q:'queue.Queue'=queue.Queue();rid=uuid.uuid4().hex.upper()
		with self._lock:self._turns[rid]=q
		try:
			ws=self._ensure();ts=date_to_string();ssml=f"<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'><voice name='{voice}'><prosody pitch='{pitch}' rate='{rate}' volume='+0%'>{escape(text)}</prosody></voice></speak>";frame=f"""X-RequestId:{rid}\r
Content-Type:application/ssml+xml\r
X-Timestamp:{ts}Z\r
Path:ssml\r
\r
{ssml}"""
			with self._send_lock:ws.send(frame)
			out=bytearray()
			while True:
				try:chunk=q.get(timeout=timeout)
				except queue.Empty as exc:raise RuntimeError('TTS 合成超时')from exc
				if chunk is None:break
				out.extend(chunk)
			if not out:raise RuntimeError('TTS 未返回音频')
			return bytes(out)
		finally:
			with self._lock:self._turns.pop(rid,None)
	def close(self)->None:
		with self._lock:ws,self._ws=self._ws,None
		if ws is not None:
			try:ws.close()
			except Exception:pass
_SHARED_TTS:Optional[EdgeTtsStreamSession]=None;_SHARED_TTS_LOCK=threading.Lock()
def default_tts(text:str,voice:str)->bytes:
	global _SHARED_TTS
	with _SHARED_TTS_LOCK:
		if _SHARED_TTS is None:_SHARED_TTS=EdgeTtsStreamSession()
		sess=_SHARED_TTS
	try:return sess.synthesize(text,voice,rate='+4%')
	except Exception:
		with _SHARED_TTS_LOCK:
			if _SHARED_TTS is sess:sess.close();_SHARED_TTS=None
		return _fresh_tts(text,voice)
def _fresh_tts(text:str,voice:str)->bytes:
	global _SHARED_TTS
	with _SHARED_TTS_LOCK:sess=EdgeTtsStreamSession();_SHARED_TTS=sess
	return sess.synthesize(text,voice,rate='+4%')
class RealtimeVoiceSession:
	def __init__(self,*,asr:Optional[Callable[[bytes],str]]=None,llm:Optional[Callable[[str,threading.Event],Iterable[str]]]=None,tts:Optional[Callable[[str,str],bytes]]=None,voice:str='zh-CN-XiaoxiaoNeural',vad:VadConfig|None=None,allow_barge_in:bool=True)->None:self.vad=VadStream(vad);self._asr=asr or default_asr;self._llm=llm or self._default_llm;self._tts=tts or default_tts;self.voice=voice;self.allow_barge_in=allow_barge_in;self._state='idle';self._lock=threading.RLock();self._epoch=0;self._cancel=threading.Event();self._speaking=False;(self.events):queue.Queue[dict[str,Any]]=queue.Queue();(self.history):list[tuple[str,str]]=[];(self.metrics):dict[str,float]={};(self._all_events):list[dict[str,Any]]=[]
	def _default_llm(self,text:str,cancel:threading.Event)->Iterable[str]:
		from app.runtime.agent_service import RuntimeService
		if getattr(self,'_svc',None)is None:self._svc=RuntimeService()
		yield from self._svc.chat_stream(text,session_id=f"voice:{id(self):x}",max_tokens=64,voice=True,cancel_event=cancel)
	@property
	def state(self)->str:
		with self._lock:return self._state
	def _set_state(self,value:str)->None:
		with self._lock:self._state=value
		self._emit({'type':'state','value':value})
	def _emit(self,ev:dict[str,Any])->None:self.events.put(ev);self._all_events.append(ev)
	def interrupt(self,reason:str='user')->dict[str,Any]:
		t0=time.perf_counter()
		with self._lock:self._cancel.set();self._epoch+=1;was_busy=self._state in('thinking','speaking');self._speaking=False
		latency_ms=(time.perf_counter()-t0)*1e3;self.metrics['last_interrupt_ms']=round(latency_ms,3);self._set_state('listening');ev={'type':'interrupted','reason':reason,'was_busy':was_busy,'latency_ms':round(latency_ms,3)};self._emit(ev);return ev
	def push_audio(self,pcm:bytes)->list[dict[str,Any]]:
		mark=len(self._all_events);was_speaking=self._speaking;bot_speaking=was_speaking and self.allow_barge_in
		for(kind,payload)in self.vad.feed(pcm,bot_speaking=bot_speaking):
			if kind=='barge_in':self.interrupt('vad_barge_in')
			elif kind=='start':self._emit({'type':'vad_start'})
			elif kind=='end':
				self._set_state('thinking')
				try:text=(self._asr(payload)or'').strip()
				except Exception as exc:self._emit({'type':'asr_error','error':str(exc)});self._set_state('listening');continue
				if text and not(was_speaking and is_backchannel(text)):self.process_turn(text)
		return list(self._all_events[mark:])
	def submit_async(self,text:str)->threading.Thread:th=threading.Thread(target=self.process_turn,args=(text,),daemon=True);th.start();return th
	def process_turn(self,text:str)->dict[str,Any]:
		value=(text or'').strip()
		if not value:return{'cancelled':False,'text':'','audio':0}
		with self._lock:self._cancel.set();self._epoch+=1;epoch=self._epoch;cancel=threading.Event();self._cancel=cancel;self._speaking=False
		self._set_state('thinking');self._emit({'type':'user','text':value});t0=time.perf_counter();splitter=SentenceSplitter();reply_parts:list[str]=[];jobs:'queue.Queue[Any]'=queue.Queue();done_map:dict[int,tuple[str,Optional[bytes],Optional[str]]]={};cv=threading.Condition();produced_total=[0];stream_done=threading.Event();state_stats:dict[str,Any]={'audio_count':0,'first_audio_ms':None};prefetch_window=3
		def still_alive()->bool:return not cancel.is_set()and self._epoch==epoch
		def worker()->None:
			while True:
				item=jobs.get()
				if item is None:return
				idx,sentence=item
				if not still_alive():
					with cv:done_map[idx]=sentence,None,'cancelled';cv.notify_all()
					continue
				try:audio=self._tts(sentence,self.voice);err=None
				except Exception as exc:audio=None;err=str(exc)
				with cv:done_map[idx]=sentence,audio,err;cv.notify_all()
		def emit_ready()->None:
			idx=0
			while still_alive():
				with cv:
					while idx not in done_map and still_alive()and not(stream_done.is_set()and idx>=produced_total[0]):cv.wait(.05)
					entry=done_map.get(idx)
					if entry is None:
						if stream_done.is_set()and idx>=produced_total[0]:return
						continue
				sent,audio,err=entry
				if not still_alive()or err=='cancelled':return
				if err is not None or not audio:self._emit({'type':'tts_error','error':err or'empty','text':sent})
				else:
					self._set_state('speaking');self._speaking=True
					if state_stats['first_audio_ms']is None:state_stats['first_audio_ms']=(time.perf_counter()-t0)*1e3
					state_stats['audio_count']+=1;self._emit({'type':'audio','text':sent,'audio':audio,'index':state_stats['audio_count']})
				idx+=1
		workers=[threading.Thread(target=worker,daemon=True)for _ in range(2)]
		for w in workers:w.start()
		consumer=threading.Thread(target=emit_ready,daemon=True);consumer.start()
		try:
			for delta in self._llm(value,cancel):
				if not still_alive():break
				reply_parts.append(delta);self._emit({'type':'delta','text':delta})
				for sent in splitter.feed(delta):jobs.put((produced_total[0],sent));produced_total[0]+=1
				while still_alive():
					with cv:backlog=produced_total[0]-len(done_map)
					if backlog<prefetch_window*2:break
					time.sleep(.005)
			if still_alive():
				for sent in splitter.flush():jobs.put((produced_total[0],sent));produced_total[0]+=1
			stream_done.set()
			with cv:cv.notify_all()
			consumer.join(timeout=6e1)
		finally:
			stream_done.set()
			with cv:cv.notify_all()
			for _ in workers:jobs.put(None)
			consumer.join(timeout=2.)
			for w in workers:w.join(timeout=2.)
			reply=''.join(reply_parts).strip()
			if reply and self._epoch==epoch:self.history.append((value,reply));self.history=self.history[-8:]
			if self._epoch==epoch:self._speaking=False;self._set_state('listening')
		cancelled=not still_alive();first_audio_ms=state_stats['first_audio_ms'];self.metrics['last_first_audio_ms']=round(first_audio_ms or-1,1);self.metrics['last_turn_ms']=round((time.perf_counter()-t0)*1e3,1);summary={'cancelled':cancelled,'text':''.join(reply_parts).strip(),'audio':state_stats['audio_count'],'first_audio_ms':self.metrics['last_first_audio_ms']};self._emit({'type':'turn_end',**summary});return summary
