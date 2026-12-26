from __future__ import annotations;import io;import os;import shutil;import subprocess;import wave;from typing import Callable,Optional;Transcriber=Callable[[bytes],str];_MODEL_CACHE:dict[str,object]={};_TRANSCRIBER_CACHE:dict[tuple[str,str,str],Transcriber]={}
class AsrUnavailable(RuntimeError):''
def _decode_to_pcm16k(data:bytes)->Optional[bytes]:
	if not data:return None
	if data[:4]in(b'RIFF',b'RF64'):
		try:
			with wave.open(io.BytesIO(data))as w:
				if w.getframerate()==16000 and w.getnchannels()==1 and w.getsampwidth()==2:return w.readframes(w.getnframes())
		except Exception:pass
	if shutil.which('ffmpeg'):
		try:
			proc=subprocess.run(['ffmpeg','-loglevel','error','-i','pipe:0','-f','s16le','-ac','1','-ar','16000','pipe:1'],input=data,capture_output=True,timeout=60)
			if proc.returncode==0 and proc.stdout:return proc.stdout
		except(OSError,subprocess.SubprocessError):pass
	return None
def _pcm_to_wav(pcm:bytes)->bytes:
	buf=io.BytesIO()
	with wave.open(buf,'wb')as w:w.setnchannels(1);w.setsampwidth(2);w.setframerate(16000);w.writeframes(pcm)
	return buf.getvalue()
def _online_transcriber()->Optional[Transcriber]:
	base=(os.environ.get('TANGRAM_ASR_API_BASE')or'').strip();key=(os.environ.get('TANGRAM_ASR_API_KEY')or'').strip()
	if not base:return None
	try:import urllib.request;import uuid
	except ImportError:return None
	model=(os.environ.get('TANGRAM_ASR_MODEL')or'whisper-1').strip();lang=(os.environ.get('TANGRAM_ASR_LANG')or'').strip();endpoint=base.rstrip('/')+'/audio/transcriptions'
	def _call(data:bytes)->str:
		pcm=_decode_to_pcm16k(data);wav=_pcm_to_wav(pcm)if pcm else data;boundary='----tangram-asr-'+uuid.uuid4().hex;fields:list[tuple[str,str]]=[('model',model)]
		if lang:fields.append(('language',lang))
		chunks:list[bytes]=[]
		for(name,value)in fields:chunks.append(f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode('utf-8'))
		chunks.append(f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="audio.wav"\r\nContent-Type: audio/wav\r\n\r\n'.encode('utf-8'));chunks.append(wav);chunks.append(f"\r\n--{boundary}--\r\n".encode('utf-8'));body=b''.join(chunks);headers={'Content-Type':f"multipart/form-data; boundary={boundary}",'Content-Length':str(len(body))}
		if key:headers['Authorization']=f"Bearer {key}"
		req=urllib.request.Request(endpoint,data=body,headers=headers,method='POST')
		with urllib.request.urlopen(req,timeout=90)as resp:import json;result=json.loads(resp.read().decode('utf-8','replace'))
		text=str(result.get('text')or'').strip()
		if not text:raise RuntimeError('在线 ASR 返回空文字')
		return text
	return _call
def whisper_transcriber(model_size:str='base',language:Optional[str]='zh')->Optional[Transcriber]:
	backend=(os.environ.get('TANGRAM_ASR_BACKEND')or'auto').strip().lower()
	if backend in('auto','online'):
		online=_online_transcriber()
		if online is not None:return online
		if backend=='online':return None
	model=(model_size or'base').strip();lang=(language or'').strip()or None;ck=backend,model,lang or''
	if backend not in('online',)and os.environ.get('TANGRAM_ASR_BACKEND','auto').strip().lower()not in('online',):
		cached=_TRANSCRIBER_CACHE.get(ck)
		if cached is not None and os.environ.get('TANGRAM_ASR_API_BASE','')=='':return cached
	if backend in('auto','faster'):
		try:
			from faster_whisper import WhisperModel;model_obj=_MODEL_CACHE.get(f"faster:{model}")
			if model_obj is None:model_obj=WhisperModel(model,device='cpu',compute_type='int8',cpu_threads=int(os.environ.get('TANGRAM_ASR_THREADS','4')));_MODEL_CACHE[f"faster:{model}"]=model_obj
			def _faster(data:bytes)->str:
				pcm=_decode_to_pcm16k(data)
				if pcm is None:raise RuntimeError('音频解码失败：需要 WAV(16k/mono/s16) 或可用的 ffmpeg')
				import numpy as np;audio=np.frombuffer(pcm,dtype=np.int16).astype(np.float32)/32768.;segments,_info=model_obj.transcribe(audio,language=lang,beam_size=int(os.environ.get('TANGRAM_ASR_BEAM','1')),vad_filter=True,initial_prompt=os.environ.get('TANGRAM_ASR_INITIAL_PROMPT','以下是简体中文普通话口语对话。'));text=''.join(seg.text for seg in segments).strip()
				if not text:raise RuntimeError('本地 ASR 未识别出文字（可能是静音或噪声）')
				return text
			_TRANSCRIBER_CACHE[ck]=_faster;return _faster
		except ImportError:
			if backend=='faster':return None
	if backend in('auto','whisper'):
		try:
			import whisper;model_obj=_MODEL_CACHE.get(f"whisper:{model}")
			if model_obj is None:model_obj=whisper.load_model(model);_MODEL_CACHE[f"whisper:{model}"]=model_obj
			def _whisper(data:bytes)->str:
				wav=_pcm_to_wav(_decode_to_pcm16k(data)or data);tmp=f"/tmp/_tga_asr_{os.getpid()}.wav"
				with open(tmp,'wb')as f:f.write(wav)
				try:result=model_obj.transcribe(tmp,language=lang,fp16=False)
				finally:
					try:os.remove(tmp)
					except OSError:pass
				text=str(result.get('text')or'').strip()
				if not text:raise RuntimeError('本地 ASR 未识别出文字（可能是静音或噪声）')
				return text
			_TRANSCRIBER_CACHE[ck]=_whisper;return _whisper
		except ImportError:
			if backend=='whisper':return None
	return None
def transcribe_audio(data:bytes)->str:
	fn=whisper_transcriber()
	if fn is None:raise AsrUnavailable('没有可用的语音转文字后端。请任选其一：\n  1) 在线：设置 TANGRAM_ASR_API_BASE / TANGRAM_ASR_API_KEY（OpenAI 兼容 /audio/transcriptions，如硅基流动 SenseVoice）\n  2) 本地：pip install faster-whisper（推荐，CPU int8 可跑）\n  3) 本地：pip install openai-whisper（需 PyTorch，体积较大）\n安装后重试；音频解码另需系统 ffmpeg。')
	return fn(data)
