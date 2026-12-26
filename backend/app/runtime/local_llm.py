from __future__ import annotations;import inspect;import os;import threading;import time;from dataclasses import dataclass,field;from pathlib import Path;from typing import Any,Iterator,Optional;from.deep_infer import DeepInferPlanner,estimate_tokens;__all__=['LLMConfig','LocalLLMInference','InferenceError']
class InferenceError(RuntimeError):pass
@dataclass
class LLMConfig:gguf_path:str='';max_tokens:int=64;context_size:int=2048;lora_adapter:str='';bf16:bool=True;threads:int=0;has_native:bool=False;backend:str='';n_ubatch:int=0;use_mlock:bool=False;flash_attn:bool=False;offload_kqv:bool=True;seed:int=-1;temperature:float=.0;top_p:float=.9;top_k:int=40;min_p:float=.0;repeat_penalty:float=1.18;stop:tuple[str,...]=();extra:dict=field(default_factory=dict)
_SIG_CACHE:dict[int,tuple[set[str],bool]]={}
def _signature_params(factory:Any)->tuple[set[str],bool]:
	key=id(factory);cached=_SIG_CACHE.get(key)
	if cached is not None:return cached
	try:sig=inspect.signature(factory)
	except(TypeError,ValueError):result=set(),True
	else:params=sig.parameters;varkw=any(p.kind is inspect.Parameter.VAR_KEYWORD for p in params.values());result=set(params),varkw
	_SIG_CACHE[key]=result;return result
class LocalLLMInference:
	def __init__(self,gguf_path:str='',max_tokens:Optional[int]=None)->None:self.config=LLMConfig(gguf_path=os.path.abspath(gguf_path)if gguf_path else'',max_tokens=64 if max_tokens is None else max_tokens);self._lock=threading.Lock();self._gen_lock=threading.Lock();(self._backend):Optional[str]=None;self._model=None;self._tokenizer=None;self._loaded_path='';(self._loaded_signature):tuple[Any,...]|None=None;(self._load_error):str='';(self._last_usage):tuple[int|None,int|None]=(None,None);(self._last_timing):dict[str,Any]={'load_ms':None,'ttft_ms':None,'generation_ms':None,'completion_tokens':0,'prompt_tokens':None,'tokens_per_second':None,'token_count_source':'none','model_path':''};self._planner=DeepInferPlanner(context_size=self.config.context_size)
	def apply_env(self,environ:Optional[dict[str,str]]=None)->'LocalLLMInference':
		env=os.environ if environ is None else environ;cfg=self.config
		def _int(key:str)->Optional[int]:
			raw=env.get(key)
			if raw is None or not raw.strip():return None
			try:return int(float(raw))
			except(ValueError,OverflowError):return None
		def _float(key:str)->Optional[float]:
			raw=env.get(key)
			if raw is None or not raw.strip():return None
			try:return float(raw)
			except ValueError:return None
		def _bool(key:str)->Optional[bool]:
			raw=env.get(key)
			if raw is None or not raw.strip():return None
			return raw.strip().lower()in('1','true','yes','on')
		threads=_int('TANGRAM_LLM_THREADS')
		if threads and threads>0:cfg.threads=threads;self._planner=DeepInferPlanner(context_size=self._planner.context_size,threads=threads)
		if(ctx:=_int('TANGRAM_LLM_CTX'))and ctx>=512:cfg.context_size=ctx;self._planner=DeepInferPlanner(context_size=ctx,threads=self._planner.threads)
		if(v:=_int('TANGRAM_LLM_N_UBATCH'))is not None and v>=0:cfg.n_ubatch=v
		if(v:=_int('TANGRAM_LLM_TOP_K'))is not None and v>=0:cfg.top_k=v
		if(v:=_int('TANGRAM_LLM_SEED'))is not None:cfg.seed=v
		for(key,attr,lo,hi)in(('TANGRAM_LLM_TEMP','temperature',.0,3.),('TANGRAM_LLM_TOP_P','top_p',.0,1.),('TANGRAM_LLM_MIN_P','min_p',.0,1.),('TANGRAM_LLM_REPEAT','repeat_penalty',.0,4.)):
			v=_float(key)
			if v is not None and lo<=v<=hi:setattr(cfg,attr,v)
		if(v:=_bool('TANGRAM_LLM_BF16'))is not None:cfg.bf16=v
		for(key,attr)in(('TANGRAM_LLM_MLOCK','use_mlock'),('TANGRAM_LLM_FLASH','flash_attn'),('TANGRAM_LLM_OFFLOAD_KQV','offload_kqv')):
			v=_bool(key)
			if v is not None:setattr(cfg,attr,v)
		raw_stop=env.get('TANGRAM_LLM_STOP')
		if raw_stop:cfg.stop=tuple(s.strip()for s in raw_stop.split('|')if s.strip())
		adapter=env.get('TANGRAM_LORA_ADAPTER','').strip()
		if adapter:cfg.lora_adapter=os.path.abspath(adapter)
		return self
	def metrics(self)->dict:result=self._planner.metrics();result.update(self.timing());return result
	def timing(self)->dict[str,Any]:
		with self._lock:result=dict(self._last_timing)
		result['loaded']=self._model is not None;result['loaded_path']=self._loaded_path
		try:
			status=Path('/proc/self/status').read_text(encoding='ascii')
			for line in status.splitlines():
				if line.startswith('VmRSS:'):result['process_rss_kib']=int(line.split()[1]);break
		except(OSError,ValueError,IndexError):result['process_rss_kib']=None
		return result
	def _engine_signature(self,backend:str,model_path:str)->tuple[Any,...]:cfg=self.config;return backend,os.path.abspath(model_path),cfg.context_size,self._planner.threads,cfg.n_batch if hasattr(cfg,'n_batch')else None,cfg.n_ubatch,cfg.use_mlock,cfg.flash_attn,cfg.offload_kqv,cfg.seed,cfg.lora_adapter,cfg.bf16
	@staticmethod
	def _usage_tokens(out:Any)->tuple[int|None,int|None]:
		if not isinstance(out,dict):return None,None
		usage=out.get('usage')
		if not isinstance(usage,dict):return None,None
		try:prompt=usage.get('prompt_tokens');completion=usage.get('completion_tokens');return int(prompt)if prompt is not None else None,int(completion)if completion is not None else None
		except(TypeError,ValueError):return None,None
	def _record_generation_timing(self,started:float,completion_tokens:int,prompt_tokens:int|None,source:str)->None:elapsed_ms=(time.monotonic()-started)*1000;self._last_timing['generation_ms']=round(elapsed_ms,1);self._last_timing['completion_tokens']=int(completion_tokens);self._last_timing['prompt_tokens']=prompt_tokens;self._last_timing['token_count_source']=source;self._last_timing['tokens_per_second']=round(completion_tokens*1000/elapsed_ms,2)if elapsed_ms>0 and completion_tokens>0 else None
	def _release_model_locked(self)->None:
		old=self._model;self._model=None;self._tokenizer=None;self._loaded_path='';self._loaded_signature=None
		if old is not None:
			close=getattr(old,'close',None)
			if callable(close):
				try:close()
				except Exception:pass
	def _draft_model(self):
		try:
			from llama_cpp.llama_speculative import LlamaPromptLookupDecoding;n=self._planner.draft_length()
			if n<=0:return None
			return LlamaPromptLookupDecoding(num_pred_tokens=int(n))
		except(ImportError,AttributeError,TypeError,ValueError):return None
	def _probe_native(self,force:bool=False)->Optional[str]:
		if not force and self._backend is not None:return self._backend or None
		import importlib.util
		for name in('llama_cpp','ctransformers','transformers'):
			try:
				if importlib.util.find_spec(name)is not None:self._backend=name;return name
			except(ImportError,ValueError):continue
		self._backend='';return None
	def load(self,model_path:str='')->'LocalLLMInference':
		requested=model_path or self.config.gguf_path
		if not requested:raise InferenceError('未指定本地权重路径（TANGRAM_MODEL / model_path）')
		path=os.path.abspath(requested);p=Path(path)
		if not p.exists():raise InferenceError(f"本地权重不存在：{p}")
		if p.is_file()and p.stat().st_size<1024*1024:raise InferenceError(f"权重文件不完整（{p.stat().st_size}B），请重新下载：{p}")
		with self._gen_lock:
			self.apply_env()
			if self._planner.context_size!=self.config.context_size or self.config.threads>0 and self._planner.threads!=self.config.threads:self._planner=DeepInferPlanner(context_size=self.config.context_size,threads=self.config.threads)
			backend=self._probe_native(force=True);self.config.gguf_path=path;self.config.backend=backend or'';self.config.has_native=backend is not None;self._load_error=''if backend else'本机没有可用的推理后端（llama_cpp / ctransformers / transformers）；请 pip install 其中之一，或改用云端 API 路径'
		return self
	def _real_infer(self,backend:str,model_path:str,prompt:str,max_tokens:int=64,system:str='')->str:
		if backend=='llama_cpp':return self._infer_llama_cpp(model_path,prompt,max_tokens)
		if backend=='ctransformers':return self._infer_ctransformers(model_path,prompt,max_tokens)
		if backend=='transformers':return self._infer_transformers(model_path,prompt,max_tokens,system)
		raise InferenceError(f"未知推理后端：{backend!r}")
	def _model_obj(self,backend:str,model_path:str):
		signature=self._engine_signature(backend,model_path)
		with self._lock:
			if self._model is not None and self._loaded_signature==signature:return self._model,self._tokenizer
			if self._model is not None:self._release_model_locked()
			started=time.monotonic()
			if backend=='llama_cpp':
				from llama_cpp import Llama;kwargs=self._engine_kwargs(Llama);draft=self._draft_model()
				if draft is not None:kwargs['draft_model']=draft
				self._model=Llama(**kwargs);self.config.threads=self._planner.threads;self._tokenizer=None
			elif backend=='ctransformers':from ctransformers import AutoModelForCausalLM;self._model=AutoModelForCausalLM.from_pretrained(model_path,model_type=self._guess_model_type(model_path),context_length=self.config.context_size,threads=self._planner.threads);self.config.threads=self._planner.threads;self._tokenizer=None
			elif backend=='transformers':self._model,self._tokenizer=self._load_hf(model_path,self.config.lora_adapter,self.config.bf16)
			else:raise InferenceError(f"未知推理后端：{backend!r}")
			self._loaded_path=os.path.abspath(model_path);self._loaded_signature=signature;self._last_timing['load_ms']=round((time.monotonic()-started)*1000,1);self._last_timing['model_path']=self._loaded_path;return self._model,self._tokenizer
	@staticmethod
	def _accepted_kwargs(factory:Any,wanted:dict[str,Any])->dict[str,Any]:
		if not wanted:return{}
		params,varkw=_signature_params(factory)
		if varkw:return dict(wanted)
		return{k:v for(k,v)in wanted.items()if k in params}
	def _engine_kwargs(self,factory:Any)->dict[str,Any]:
		cfg=self.config;threads=self._planner.threads;n_batch=max(64,min(512,cfg.context_size));wanted:dict[str,Any]={'model_path':cfg.gguf_path,'n_ctx':cfg.context_size,'n_threads':threads,'n_threads_batch':threads,'n_batch':n_batch,'n_ubatch':cfg.n_ubatch or min(n_batch,256),'use_mmap':True,'use_mlock':cfg.use_mlock,'flash_attn':cfg.flash_attn,'offload_kqv':cfg.offload_kqv,'seed':cfg.seed,'verbose':False}
		if cfg.stop:wanted['stop']=list(cfg.stop)
		return self._accepted_kwargs(factory,wanted)
	def _sampling_kwargs(self,model:Any,max_tokens:int)->dict[str,Any]:
		cfg=self.config;wanted:dict[str,Any]={'max_tokens':max_tokens,'temperature':cfg.temperature,'top_p':cfg.top_p,'top_k':cfg.top_k,'min_p':cfg.min_p,'repeat_penalty':cfg.repeat_penalty,'stop':list(cfg.stop),'cache_prompt':True};call=getattr(model,'__call__',None)
		if call is None:return wanted
		return self._accepted_kwargs(call,wanted)
	@staticmethod
	def _guess_model_type(path:str)->str:
		name=os.path.basename(path).lower()
		for key in('qwen','llama','mistral','gpt2','phi','gemma'):
			if key in name:return key
		return'llama'
	@staticmethod
	def _clean_output(text:str)->str:
		import re;s=(text or'').strip()
		if not s:return''
		if'```'in s:
			import json;m=re.search('```(?:json|text|markdown)?\\s*(.*?)\\s*```',s,re.S|re.I);body=m.group(1)if m else s.replace('```','')
			try:
				obj=json.loads(body)
				if isinstance(obj,dict):
					for k in('message','content','text'):
						if isinstance(obj.get(k),str)and obj[k].strip():body=obj[k];break
			except ValueError:
				jm=re.search('"(?:message|content|text)"\\s*:\\s*"([^"]+)',body)
				if jm:body=jm.group(1)
			s=body.strip()
		s=re.sub('^\\s*(?:assistant|user|system|助理)\\s*[:：]\\s*','',s,flags=re.I);cut=re.search('(?i)(?:\\n|\\s{2,})\\s*(?:assistant|user|system|助理)\\s*[:：]|<\\|im_|\\n\\s*【|(?:^|\\n)\\s*#{1,6}\\s',s)
		if cut:s=s[:cut.start()]
		s=s.replace('。”。','。”').replace('。。','。');s=re.sub('(.)\\1{2,}','\\1\\1',s);s=re.sub('[ \\t]{2,}',' ',s);s=re.sub('(?:作为一个人工智能|我很乐意帮助您|请问还有什么可以帮您|希望对你有帮助)[，,。]?','',s);s=s.lstrip(' \t\r\n，。！？!?：:；;,.-—')
		if s and s[-1]not in'。！？!?'and len(s)>=8:s+='。'
		parts=re.split('(?<=[。！？!?])',s);out=''
		for part in parts:
			if len(out)+len(part)>160 and out:break
			out+=part
			if out.endswith(('。','！','？','!','?'))and len(out)>=24:break
		return out.strip()
	def _load_hf(self,model_path:str,adapter:str='',bf16:bool=False):
		import torch;from transformers import AutoModelForCausalLM,AutoTokenizer;p=Path(model_path)
		if p.is_dir():tok=AutoTokenizer.from_pretrained(str(p),local_files_only=True);model=AutoModelForCausalLM.from_pretrained(str(p),local_files_only=True,dtype=torch.bfloat16 if bf16 else torch.float32)
		else:
			parent=p.parent
			if not(parent/'config.json').is_file():raise InferenceError(f"transformers 加载单个 GGUF 需要同目录的 config.json 与 tokenizer；未找到 {parent/'config.json'}。请改用 llama_cpp / ctransformers")
			tok=AutoTokenizer.from_pretrained(str(parent),local_files_only=True);model=AutoModelForCausalLM.from_pretrained(str(parent),gguf_file=p.name,local_files_only=True,dtype=torch.bfloat16 if bf16 else torch.float32)
		if adapter and Path(adapter).is_dir():
			try:from peft import PeftModel
			except ImportError as exc:raise InferenceError('加载 LoRA 适配器需要安装 peft')from exc
			manifest_path=Path(adapter)/'manifest.json'
			if manifest_path.is_file():
				import json;manifest=json.loads(manifest_path.read_text(encoding='utf-8'));expected_base=manifest.get('base_fingerprint','')
				if expected_base and expected_base!=self._base_fingerprint(model_path):raise InferenceError('LoRA 适配器与当前基座指纹不匹配，已拒绝加载')
			model=PeftModel.from_pretrained(model,adapter,is_trainable=False)
		torch.set_num_threads(max(1,self._planner.threads));model.eval();return model,tok
	def _infer_llama_cpp(self,model_path:str,prompt:str,max_tokens:int)->str:
		model,_=self._model_obj('llama_cpp',model_path);out=model(prompt,**self._sampling_kwargs(model,max_tokens))
		try:text=str(out['choices'][0]['text']).strip()
		except(KeyError,IndexError,TypeError)as exc:raise InferenceError(f"llama_cpp 返回结构异常：{str(out)[:200]}")from exc
		self._last_usage=self._usage_tokens(out);return self._clean_output(text)
	def _infer_ctransformers(self,model_path:str,prompt:str,max_tokens:int)->str:
		model,_=self._model_obj('ctransformers',model_path);cfg=self.config;text=model(prompt,max_new_tokens=max_tokens,temperature=cfg.temperature,top_p=cfg.top_p,top_k=cfg.top_k,repetition_penalty=cfg.repeat_penalty)
		if not isinstance(text,str):text=str(text)
		if text.startswith(prompt):text=text[len(prompt):]
		return self._clean_output(text)
	@staticmethod
	def _base_fingerprint(model_path:str)->str:
		import hashlib;p=Path(model_path);base=p if p.is_dir()else p.parent;h=hashlib.sha256();cfg=base/'config.json'
		if cfg.is_file():h.update(cfg.read_bytes())
		weights=sorted(base.glob('*.safetensors'));h.update('|'.join(f"{w.name}:{w.stat().st_size}"for w in weights).encode());return h.hexdigest()
	def _infer_transformers(self,model_path:str,prompt:str,max_tokens:int,system:str='')->str:
		import torch;model,tok=self._model_obj('transformers',model_path);cfg=self.config
		if getattr(tok,'chat_template',None):messages=([{'role':'system','content':system.strip()}]if system.strip()else[])+[{'role':'user','content':prompt.strip()}];rendered=tok.apply_chat_template(messages,tokenize=False,add_generation_prompt=True)
		else:rendered=(system.strip()+'\n\n'if system.strip()else'')+prompt.strip()
		encoded=tok(rendered,return_tensors='pt',truncation=True,max_length=self.config.context_size);prompt_tokens=int(encoded['input_ids'].shape[-1]);sample=cfg.temperature>0;kwargs:dict[str,Any]={'max_new_tokens':max(1,min(int(max_tokens),self.config.max_tokens*2 if max_tokens<=0 else int(max_tokens))),'do_sample':sample,'repetition_penalty':max(cfg.repeat_penalty,1.1),'no_repeat_ngram_size':3,'eos_token_id':getattr(model.generation_config,'eos_token_id',None)or tok.eos_token_id,'pad_token_id':tok.pad_token_id if tok.pad_token_id is not None else tok.eos_token_id,'use_cache':True}
		if sample:kwargs.update(temperature=cfg.temperature,top_p=cfg.top_p,top_k=cfg.top_k)
		from transformers import StoppingCriteria
		class _ReplyStop(StoppingCriteria):
			def __call__(self,input_ids,scores,**kw):
				text=tok.decode(input_ids[0][prompt_tokens:],skip_special_tokens=True)
				if text.count('```')%2==1:return False
				ends=sum(text.count(ch)for ch in'。！？!?');return bool(ends>=2 or ends>=1 and len(text)>=36 or len(text)>=140 or re.search('(?i)\\n\\s*(assistant|user)\\s*:',text))
		import re;kwargs['stopping_criteria']=[_ReplyStop()]
		with torch.inference_mode():generated=model.generate(**encoded,**kwargs)
		new_tokens=generated[0][prompt_tokens:];self._last_usage=prompt_tokens,int(new_tokens.numel());text=self._clean_output(tok.decode(new_tokens,skip_special_tokens=True));self._last_timing['token_count_source']='exact_tokenizer';return text
	def _check_plan(self,plan:Any)->None:
		if plan.prompt_tokens>=self._planner.context_size:raise InferenceError(f"prompt 约 {plan.prompt_tokens} token，超过上下文上限 {self._planner.context_size}；请缩短输入或调大 context_size")
	def generate(self,prompt:str,system:str='',max_tokens:Optional[int]=None)->str:
		if not self.config.gguf_path:raise InferenceError('尚未 load() 任何本地权重')
		backend=self._probe_native()
		if backend is None:raise InferenceError(self._load_error or'没有可用的本地推理后端')
		limit=int(max_tokens or self.config.max_tokens)
		with self._gen_lock:
			plan=self._planner.plan(system,prompt,limit);self._check_plan(plan);warm=time.monotonic();self._model_obj(backend,self.config.gguf_path);self._last_timing['load_ms']=round((time.monotonic()-warm)*1000,1);started=time.monotonic();self._last_timing['ttft_ms']=None;self._last_usage=None,None;text=self._real_infer(backend,self.config.gguf_path,prompt if backend=='transformers'else plan.prompt,plan.max_tokens,system)
			if not text:raise InferenceError('本地模型本次没有产出任何文本（不伪造输出）')
			prompt_tokens,completion_tokens=self._last_usage;source='exact_tokenizer'if backend=='transformers'else'backend_usage'if completion_tokens is not None else'estimated'
			if completion_tokens is None:completion_tokens=estimate_tokens(text)
			if prompt_tokens is None:prompt_tokens=plan.prompt_tokens
			latency_ms=(time.monotonic()-started)*1000;self._record_generation_timing(started,completion_tokens,prompt_tokens,source);self._planner.record(prompt_tokens=prompt_tokens,completion_tokens=completion_tokens,latency_ms=latency_ms);return text
	def stream(self,prompt:str,system:str='',max_tokens:Optional[int]=None,chunk_size:int=8,cancel_event:Any=None)->Iterator[str]:
		if not self.config.gguf_path:raise InferenceError('尚未 load() 任何本地权重')
		backend=self._probe_native()
		if backend is None:raise InferenceError(self._load_error or'没有可用的本地推理后端')
		limit=int(max_tokens or self.config.max_tokens)
		with self._gen_lock:yield from self._stream_locked(backend,prompt,system,limit,max(1,chunk_size),cancel_event)
	def _stream_locked(self,backend:str,prompt:str,system:str,limit:int,chunk_size:int,cancel_event:Any=None)->Iterator[str]:
		plan=self._planner.plan(system,prompt,limit);self._check_plan(plan)
		if backend=='llama_cpp':warm=time.monotonic();self._model_obj('llama_cpp',self.config.gguf_path);self._last_timing['load_ms']=round((time.monotonic()-warm)*1000,1)
		started=time.monotonic();pieces:list[str]=[];self._last_timing['ttft_ms']=None;stream_tokens=0;final_usage=None,None
		if backend=='llama_cpp':
			model,_=self._model_obj('llama_cpp',self.config.gguf_path)
			try:
				kwargs=self._sampling_kwargs(model,plan.max_tokens);kwargs['stream']=True
				for part in model(plan.prompt,**kwargs):
					p_tokens,c_tokens=self._usage_tokens(part)
					if c_tokens is not None:final_usage=p_tokens,c_tokens
					piece=str(part['choices'][0].get('text',''))
					if piece:
						stream_tokens+=1
						if not pieces:self._last_timing['ttft_ms']=round((time.monotonic()-started)*1000,1)
						pieces.append(piece);yield piece
				prompt_tokens,completion_tokens=final_usage;source='backend_usage'if completion_tokens is not None else'stream_chunks'
				if completion_tokens is None:completion_tokens=stream_tokens
				if prompt_tokens is None:prompt_tokens=plan.prompt_tokens
				latency_ms=(time.monotonic()-started)*1000;self._record_generation_timing(started,completion_tokens,prompt_tokens,source);self._planner.record(prompt_tokens=prompt_tokens,completion_tokens=completion_tokens,latency_ms=latency_ms);return
			except Exception as exc:
				delivered=''.join(pieces)
				if delivered:self._planner.record(prompt_tokens=plan.prompt_tokens,completion_tokens=estimate_tokens(delivered),latency_ms=(time.monotonic()-started)*1000);raise InferenceError(f"原生流式中断（已输出 {len(delivered)} 字符，不重试以免重复）：{exc}")from exc
		if backend=='transformers':yield from self._stream_transformers(prompt,plan.max_tokens,system,started,cancel_event);return
		text=self._real_infer(backend,self.config.gguf_path,prompt,plan.max_tokens,system)
		if not text:raise InferenceError('本地模型本次没有产出任何文本（不伪造输出）')
		p_tok,c_tok=self._last_usage;p_tok=p_tok if p_tok is not None else plan.prompt_tokens;c_tok=c_tok if c_tok is not None else estimate_tokens(text);self._record_generation_timing(started,c_tok,p_tok,'estimated');self._planner.record(prompt_tokens=p_tok,completion_tokens=c_tok,latency_ms=(time.monotonic()-started)*1000)
		for i in range(0,len(text),chunk_size):yield text[i:i+chunk_size]
	def _stream_transformers(self,prompt:str,max_tokens:int,system:str,started:float,cancel_event:Any=None)->Iterator[str]:
		import re as _re;import torch;from transformers import StoppingCriteria,TextIteratorStreamer;model,tok=self._model_obj('transformers',self.config.gguf_path);cfg=self.config
		if getattr(tok,'chat_template',None):messages=([{'role':'system','content':system.strip()}]if system.strip()else[])+[{'role':'user','content':prompt.strip()}];rendered=tok.apply_chat_template(messages,tokenize=False,add_generation_prompt=True)
		else:rendered=(system.strip()+'\n\n'if system.strip()else'')+prompt.strip()
		encoded=tok(rendered,return_tensors='pt',truncation=True,max_length=self.config.context_size);prompt_tokens=int(encoded['input_ids'].shape[-1]);sample=cfg.temperature>0;kwargs:dict[str,Any]={'max_new_tokens':max(1,min(int(max_tokens),cfg.max_tokens*2 if max_tokens<=0 else int(max_tokens))),'do_sample':sample,'repetition_penalty':max(cfg.repeat_penalty,1.1),'no_repeat_ngram_size':3,'eos_token_id':getattr(model.generation_config,'eos_token_id',None)or tok.eos_token_id,'pad_token_id':tok.pad_token_id if tok.pad_token_id is not None else tok.eos_token_id,'use_cache':True}
		if sample:kwargs.update(temperature=cfg.temperature,top_p=cfg.top_p,top_k=cfg.top_k)
		class _StreamStop(StoppingCriteria):
			def __call__(self,input_ids,scores,**kw):
				if cancel_event is not None and cancel_event.is_set():return True
				text=tok.decode(input_ids[0][prompt_tokens:],skip_special_tokens=True)
				if text.count('```')%2==1:return False
				ends=sum(text.count(ch)for ch in'。！？!?');return bool(ends>=2 or ends>=1 and len(text)>=36 or len(text)>=140 or _re.search('(?i)\\n\\s*(assistant|user)\\s*:',text))
		kwargs['stopping_criteria']=[_StreamStop()];streamer=TextIteratorStreamer(tok,skip_prompt=True,skip_special_tokens=True,timeout=120);errs:list[Any]=[]
		def _run():
			try:
				with torch.inference_mode():model.generate(**encoded,**kwargs,streamer=streamer)
			except BaseException as e:errs.append(e);streamer.end()
		th=threading.Thread(target=_run,daemon=True);th.start();pieces:list[str]=[]
		try:
			for piece in streamer:
				if not piece:continue
				if cancel_event is not None and cancel_event.is_set():break
				if not pieces:self._last_timing['ttft_ms']=round((time.monotonic()-started)*1000,1)
				pieces.append(piece);yield piece
		finally:
			if th.is_alive():th.join(timeout=15)
		if not pieces and errs:raise InferenceError(f"本地流式推理失败：{errs[0]}")
		if not pieces and not(cancel_event is not None and cancel_event.is_set()):raise InferenceError('本地模型本次没有产出任何文本（不伪造输出）')
		c_tok=len(tok.encode(''.join(pieces),add_special_tokens=False));self._last_usage=prompt_tokens,int(c_tok);self._record_generation_timing(started,int(c_tok),prompt_tokens,'exact_tokenizer');self._planner.record(prompt_tokens=prompt_tokens,completion_tokens=int(c_tok),latency_ms=(time.monotonic()-started)*1000)
	def warmup(self,system:str='')->dict:
		started=time.monotonic()
		try:self.generate('hi',system=system,max_tokens=1);return{'ok':True,'latency_ms':round((time.monotonic()-started)*1000,1)}
		except Exception as exc:return{'ok':False,'error':str(exc)}
	def dispose(self)->None:
		with self._gen_lock,self._lock:self._release_model_locked()