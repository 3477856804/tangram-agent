from __future__ import annotations;import json;import os;import subprocess;import threading;import time;import urllib.request;from datetime import datetime,timezone;from pathlib import Path;from typing import Iterator,Optional,Any;from urllib.parse import urlsplit;from..sandbox import SandboxPolicyError,safe_env,validate_command;from.local_llm import InferenceError,LocalLLMInference;from.memory import MemoryStore;__all__=['RuntimeService','RuntimeNotConfigured']
class RuntimeNotConfigured(RuntimeError):pass
_SYSTEM='一两句自然中文直答；别客套，不编造，不知道直说。';_VOICE_SYSTEM='你是 TGA，通话中用自然口语简短回答一两句，不用 Markdown、编号或代码符号。'
class RuntimeService:
	def __init__(self,data_dir:str|Path='',*,local_model:str='',api_base:str='',api_key:str='',api_model:str='')->None:
		root=Path(data_dir or os.environ.get('TANGRAM_DATA')or Path.home()/'.tangram');self.data_dir=root;self.data_dir.mkdir(parents=True,exist_ok=True);self.workspace=self.data_dir/'agent_ws';self.workspace.mkdir(parents=True,exist_ok=True);self.memory=MemoryStore(self.data_dir/'memory');self._layers=None;self._layers_loaded=False;self.local_model=local_model or os.environ.get('TANGRAM_MODEL','');self.api_base=(api_base or os.environ.get('TANGRAM_API_BASE','')).rstrip('/');self.api_key=api_key or os.environ.get('TANGRAM_API_KEY','');self.api_model=api_model or os.environ.get('TANGRAM_API_MODEL','');(self._llm):Optional[LocalLLMInference]=None;self._llm_lock=threading.Lock();(self._warmup):Optional[dict]=None;(self._backend_probe):Optional[str]=None;self._brain=None;self._brain_loaded=False
		if self.local_model and os.environ.get('TANGRAM_LLM_WARMUP')=='1':self._start_warmup()
	def _local_llm(self)->LocalLLMInference:
		llm=self._llm
		if llm is not None:return llm
		with self._llm_lock:
			if self._llm is None:self._llm=LocalLLMInference(self.local_model).load(self.local_model)
			return self._llm
	def _start_warmup(self)->None:
		def _run()->None:
			try:llm=self._local_llm();self._warmup=llm.warmup(_SYSTEM)
			except Exception as exc:self._warmup={'ok':False,'error':str(exc)}
		threading.Thread(target=_run,name='tangram-llm-warmup',daemon=True).start()
	@property
	def memory_layers(self):
		if not self._layers_loaded:
			self._layers_loaded=True
			try:from im.audit import AuditLog;from im.memory import MemoryStore as LayeredMemoryStore
			except Exception:self._layers=None
			else:audit=AuditLog(self.data_dir/'im_audit.jsonl');self._layers=LayeredMemoryStore(self.data_dir/'memory_layers.json',audit=audit)
		return self._layers
	def remember_fact(self,text:str,**kwargs)->dict:
		layers=self.memory_layers
		if layers is None:return{'ok':False,'fact':None,'reason':'layers-unavailable'}
		return layers.save_fact(text,**kwargs)
	def forget_fact(self,query:str)->dict:
		layers=self.memory_layers
		if layers is None:return{'ok':False,'deleted':0,'ids':[]}
		return layers.forget_fact(query)
	def recall_facts(self,query:str='',**kwargs)->list:
		layers=self.memory_layers
		if layers is None:return[]
		if(query or'').strip():return layers.search_facts(query)
		return layers.list_facts(**kwargs)
	def session_summary(self,key:str='')->list:
		layers=self.memory_layers
		if layers is None:return[]
		return layers.session_summary(key or'default')
	def _learn_turn_layers(self,session_key:str,role:str,text:str)->None:
		try:
			layers=self.memory_layers
			if layers is not None:layers.learn_turn(session_key,role,text)
		except Exception:pass
	def _deterministic(self,text:str,session_key:str)->Optional[str]:
		if not self._brain_loaded:
			self._brain_loaded=True
			try:from im.brain import Brain;self._brain=Brain(deliver=self._deliver_reminder,memory=self.memory_layers)
			except Exception:self._brain=None
		try:
			intent=self._tool_intent(text,session_key)
			if intent:return intent
		except Exception as exc:return f"工具执行未完成：{type(exc).__name__}"
		if self._brain is None:return None
		try:return self._brain.handle(text,session_key,learn=False)
		except Exception:return None
	def _workspace_target(self,rel:str)->Path:root=self.workspace.resolve();candidate=(root/rel).resolve();candidate.relative_to(root);return candidate
	def _tool_intent(self,text:str,session_key:str)->Optional[str]:
		import re;m=re.search('(?:把|将)\\s*([A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*)\\s*(?:改成|改为|修改为|设置为)\\s*[\\"\']?([^\\"\'\\s。，]+)',text)
		if m:path=self._workspace_target(m.group(1));path.parent.mkdir(parents=True,exist_ok=True);tmp=path.with_name(f".{path.name}.{os.getpid()}.tmp");tmp.write_text(m.group(2),encoding='utf-8');os.replace(tmp,path);return f"已把 {m.group(1)} 改成 {m.group(2)}，文件已写入工作区。"
		m=re.search('(?:记住|记下|请记)[:：]?\\s*(?:我(?:叫|名字是|偏好|喜欢))?\\s*([^，。！？,.!?]{1,40})',text)
		if m and not re.search('[？?]|什么|吗',text):
			val=m.group(1).strip()
			if val:
				key='person.display_name'if re.search('我叫|名字是|我的名字',text)else'preference.tone'if re.search('偏好|喜欢|语气|风格',text)else'user.note'
				try:self.memory.facet_upsert(key,val,source='user')
				except ValueError as exc:return f"没记下：{exc}"
				return f"记住了 [{key}] {val}。"
		if re.search('我(?:叫|的名字)(?:什么|啥)|我的名字.{0,4}(?:什么|啥)|说话风格.{0,6}(?:偏好|喜欢)',text):
			active={r['key']:r['value']for r in self.memory.list_facets()if r.get('status')=='active'};name,tone=active.get('person.display_name'),active.get('preference.tone')
			if re.search('我(?:叫|的名字)|我的名字',text)and name:return f"你叫{name}"+(f"，偏好{tone.removeprefix('说话')}。"if tone and('风格'in text or'偏好'in text)else'。')
			if tone and('风格'in text or'偏好'in text):return f"你偏好{tone.removeprefix('说话')}。"
			if re.search('我(?:叫|的名字)|我的名字',text):return'我还没记下你的名字，你告诉我后就能记住。'
			return'我还没记下你的说话风格偏好，你可以现在告诉我。'
		if re.search('(?:明天|明日).{0,8}(?:安排|日程)|你(?:知道|记得)我明天',text):
			rows=[r['value']for r in self.memory.list_facets()if r.get('status')=='active'and str(r.get('key','')).startswith(('schedule','plan.tomorrow','todo'))]
			if rows:return'你明天的安排：'+'；'.join(rows[:3])+'。'
			return'我没存你的明日日程，所以不知道。你告诉我安排，我可以现在记下。'
		if re.search('(?:推到|推送到|push\\s*到)\\s*(?:Gitee|gitee)|git\\s*push',text,re.I):
			if not(self.workspace/'.git').exists():return'没法推送：当前工作区还没关联 Git 仓库。把项目目录设为工作区后再推。'
			proc=subprocess.run(['git','push'],cwd=str(self.workspace),capture_output=True,text=True,timeout=60,env=safe_env(self.workspace));import re as _re;msg=_re.sub('https://[^@\\s]+@','https://***@',((proc.stdout or'')+' '+(proc.stderr or'')).strip())[-300:];return f"git push 完成：{msg}"if proc.returncode==0 else f"git push 失败（exit={proc.returncode}）：{msg}"
		return None
	def _deliver_reminder(self,key:str,text:str)->None:print(f"[reminder] {key}: {text}",flush=True)
	def _cloud_config(self)->Optional[tuple[str,str,str]]:
		if self.api_base and self.api_key and self.api_model:return self.api_base,self.api_key,self.api_model
		return None
	def _model_stream(self,prompt:str,max_tokens:int=48,voice:bool=False,cancel_event:Any=None)->Iterator[str]:
		cfg=self._cloud_config()
		if cfg is not None:yield from self._cloud_stream(cfg,prompt);return
		if self.local_model:llm=self._local_llm();sys_prompt=_VOICE_SYSTEM if voice else _SYSTEM;yield from llm.stream(prompt,system=sys_prompt,max_tokens=max_tokens,cancel_event=cancel_event);return
		raise RuntimeNotConfigured('未配置任何模型：请设置 TANGRAM_MODEL（本地模型）或 TANGRAM_API_BASE / TANGRAM_API_KEY / TANGRAM_API_MODEL（云端 API）。不会用模板或检索式占位文本冒充模型回复。')
	def _cloud_stream(self,cfg:tuple[str,str,str],prompt:str,chunk_size:int=8)->Iterator[str]:
		base,key,model=cfg;parsed=urlsplit(base)
		if parsed.scheme not in('http','https')or not parsed.hostname:raise RuntimeNotConfigured('云端 API 地址必须是 http(s) 且带主机名')
		body=json.dumps({'model':model,'messages':[{'role':'system','content':_SYSTEM},{'role':'user','content':prompt}],'temperature':.3,'max_tokens':512,'stream':True},ensure_ascii=False).encode('utf-8');req=urllib.request.Request(base+'/chat/completions',data=body,headers={'Content-Type':'application/json','Authorization':'Bearer '+key,'Accept':'text/event-stream, application/json'},method='POST')
		with urllib.request.urlopen(req,timeout=60)as resp:
			content_type=(resp.headers.get('Content-Type')or'').lower()
			if'text/event-stream'in content_type:
				produced=False
				for raw in resp:
					line=raw.decode('utf-8',errors='replace').strip()
					if not line.startswith('data:'):continue
					data_str=line[len('data:'):].strip()
					if not data_str or data_str=='[DONE]':continue
					try:obj=json.loads(data_str)
					except json.JSONDecodeError:continue
					try:delta=obj['choices'][0].get('delta',{}).get('content')or''
					except(KeyError,IndexError,TypeError):continue
					if delta:produced=True;yield delta
				if not produced:raise RuntimeNotConfigured('SSE 流未返回任何内容；不伪造回复')
				return
			data=json.loads(resp.read().decode('utf-8'))
		try:content=str(data['choices'][0]['message']['content']or'').strip()
		except(KeyError,IndexError,TypeError)as exc:raise RuntimeNotConfigured(f"云端 API 返回结构异常：{str(data)[:200]}")from exc
		if not content:raise RuntimeNotConfigured('云端 API 返回空内容；不伪造回复')
		for i in range(0,len(content),max(1,chunk_size)):yield content[i:i+max(1,chunk_size)]
	@staticmethod
	def _compact_history(entries:list,*,recent_full:int=2,snippet_chars:int=28,max_chars:int=220)->str:
		lines:list[str]=[];seen:list[set[str]]=[];n=len(entries)
		for(i,e)in enumerate(entries):
			body=' '.join(str(e.text).split());limit=92 if i>=n-recent_full else snippet_chars
			if len(body)>limit:body=body[:limit]+'…'
			norm=''.join(ch for ch in body if not ch.isdigit())
			grams={norm[j:j+2]for j in range(max(0,len(norm)-1))}
			if i<n-recent_full and grams and any(len(grams&prev)>=0.75*min(len(grams),len(prev))for prev in seen):continue
			seen.append(grams);lines.append(f"{'u'if e.role=='user'else'a'}:{body}")
		if len(lines)>5:lines=lines[:2]+['…']+lines[-3:]
		out='\n'.join(lines);return out[-max_chars:]if len(out)>max_chars else out
	def _assemble_prompt(self,text:str,session_id:str)->str:
		import re
		if not re.search('刚才|之前|那个|它|第二步|接着|继续',text):return text
		turns=[e for e in self.memory.load_turns(session_id=session_id,limit=16)if not(e.role=='user'and e.text.strip()==text.strip())and len(e.text.strip())>=4]
		grams={text[i:i+2]for i in range(max(0,len(text)-1))};scored=[]
		for e in turns:
			body=' '.join(e.text.split());eg={body[i:i+2]for i in range(max(0,len(body)-1))};hit=len(grams&eg)
			if hit>0:scored.append((hit,e.ts,body))
		scored.sort(key=lambda x:(-x[0],-x[1]));snippet=scored[0][2][:48]if scored else''
		if not snippet and turns:snippet=' '.join(turns[-1].text.split())[:48]
		if snippet:
			if scored and len(scored[0][2])>48:snippet+='…'
			return'上文：'+snippet+'\n'+text
		return text
	def chat_stream(self,text:str,session_id:str='default',max_tokens:int=48,voice:bool=False,cancel_event:Any=None)->Iterator[str]:
		text=(text or'').strip()
		if not text:raise ValueError('空消息')
		self.memory.add_turn('user',text,session_id=session_id);self._learn_turn_layers(session_id,'user',text);direct=self._deterministic(text,session_id)
		if direct:answer=LocalLLMInference._clean_output(direct);self.memory.add_turn('assistant',answer,session_id=session_id);self._learn_turn_layers(session_id,'assistant',answer);yield from(answer[i:i+12]for i in range(0,len(answer),12));return
		prompt=self._assemble_prompt(text,session_id);pieces:list[str]=[]
		for piece in self._model_stream(prompt,max_tokens=max_tokens,voice=voice,cancel_event=cancel_event):
			if not piece:continue
			pieces.append(piece);yield piece
		answer=LocalLLMInference._clean_output(''.join(pieces))
		if not answer and(cancel_event is None or not cancel_event.is_set()):raise RuntimeNotConfigured('本次没有拿到任何真实回复内容（不伪造）')
		if answer:self.memory.add_turn('assistant',answer,session_id=session_id);self._learn_turn_layers(session_id,'assistant',answer)
	def chat(self,text:str,session_id:str='default')->str:return''.join(self.chat_stream(text,session_id=session_id)).strip()
	def exec_tool(self,name:str,args:dict)->str:
		if name=='current_time':now=datetime.now();utc=datetime.now(timezone.utc);return f"本地时间：{now.strftime('%Y-%m-%d %H:%M:%S')} （星期{'一二三四五六日'[now.weekday()]}）；UTC：{utc.strftime('%Y-%m-%d %H:%M:%S')}"
		if name=='recall_memory':
			query=str(args.get('query')or'');lines=[f"- [{f.key}] {f.value}"for(f,_s)in self.memory.facet_recall(query,k=3)]
			if not query:lines+=[f"- [核心记忆] {t}"for(_cid,t)in self.memory.list_core()[:3]]
			lines+=[f"- {e.role}: {e.text}"for(e,_s)in self.memory.nearest_neighbors(query,k=4)];return'\n'.join(lines)[:2000]if lines else'没有检索到相关记忆。'
		if name=='remember_note':
			note=str(args.get('text')or'').strip()
			if not note:return'工具执行失败：text 为空'
			return f"已记入长期核心记忆（id={self.memory.core_commit(note)}）：{note}"
		if name=='remember_facet':
			key=str(args.get('key')or'').strip().lower();value=str(args.get('value')or args.get('text')or'').strip()
			if not key or not value:return'工具执行失败：key 和 value 不能为空'
			proposed=args.get('propose')is True
			try:facet=self.memory.facet_propose(key,value,evidence=str(args.get('evidence')or''))if proposed else self.memory.facet_upsert(key,value,source=str(args.get('source')or'user'),evidence=str(args.get('evidence')or''))
			except ValueError as exc:return f"工具执行失败：{exc}"
			suffix='，等你确认后生效'if facet.status=='proposed'else'';return f"记住了 [{facet.key}] {facet.value}{suffix}"
		if name=='list_facets':
			rows=self.memory.list_facets()
			if not rows:return'还没有按维度记录偏好或习惯。'
			return'\n'.join(f"- [{r['key']}] {r['value']}（{r['status']}）"for r in rows)[:2000]
		if name=='approve_facet':
			key=str(args.get('key')or'').strip().lower()
			if self.memory.facet_approve(key):return f"已确认 [{key}]，之后会主动用上。"
			return f"没有待确认的维度 [{key}]。"
		if name=='remember_fact':
			text=str(args.get('text')or'').strip()
			if not text:return'工具执行失败：text 为空'
			kwargs:dict={}
			if args.get('source'):kwargs['source']=str(args['source'])
			if isinstance(args.get('tags'),list):kwargs['tags']=[str(t)for t in args['tags']]
			if args.get('shared')is True or args.get('scope')=='shared':kwargs['shared']=True
			res=self.remember_fact(text,**kwargs)
			if res['ok']:fact=res['fact'];return f"记住了：{text[:60]}（id={fact.id}，已进长期记忆，可随时让我忘记）"
			if res['reason']=='secret-rejected':return'这条内容里有密钥/令牌类信息，我不能记进记忆（已拒绝保存）。'
			if res['reason']=='remember-off':return'长期记忆开关是关着的，这次没记。先打开 remember 开关再让我记。'
			if res['reason']=='too-long':return'这条太长了（超过 2000 字），没记进去，拆短一点再让我记。'
			if res['reason']=='layers-unavailable':return'工具执行失败：三层记忆模块不可用（im 包未加载）'
			return'这次没记进去，换个说法再试试。'
		if name=='forget_fact':
			query=str(args.get('query')or args.get('text')or'').strip()
			if not query:return'工具执行失败：query 为空'
			res=self.forget_fact(query)
			if res['deleted']:return f"已忘记 {res['deleted']} 条相关记忆，删后不可恢复。"
			return f"没找到和「{query[:40]}」相关的长期记忆，没删任何东西。"
		if name=='recall_facts':
			query=str(args.get('query')or'');kwargs={}
			if args.get('source'):kwargs['source']=str(args['source'])
			if isinstance(args.get('tags'),list):kwargs['tags']=[str(t)for t in args['tags']]
			if args.get('scope')in('private','shared'):kwargs['scope']=str(args['scope'])
			facts=self.recall_facts(query,**kwargs)
			if not facts:return'没有检索到相关长期事实。'
			lines=[f"- [{f.scope}] {f.text}（id={f.id}）"for f in facts];return'\n'.join(lines)[:2000]
		if name=='session_summary':
			key=str(args.get('session_id')or args.get('key')or'default');points=self.session_summary(key)
			if not points:return'该会话暂无摘要要点。'
			return'\n'.join(f"- {p}"for p in points)[:2000]
		if name=='write_file':
			rel,content=str(args.get('path')or''),str(args.get('content')or'')
			if not rel or len(content)>1048576:return'工具执行失败：path 必填且 content 不能超过 1 MiB'
			try:path=self._workspace_target(rel);path.parent.mkdir(parents=True,exist_ok=True);tmp=path.with_name(f".{path.name}.{os.getpid()}.tmp");tmp.write_text(content,encoding='utf-8');os.replace(tmp,path);return f"已写入 {rel}（{len(content)} 字符）"
			except(ValueError,OSError)as exc:return f"工具执行失败：{exc}"
		if name=='read_file':
			try:
				path=self._workspace_target(str(args.get('path')or''))
				if not path.is_file()or path.stat().st_size>1048576:return'工具执行失败：文件不存在或超过 1 MiB'
				return path.read_text(encoding='utf-8')
			except(ValueError,OSError)as exc:return f"工具执行失败：{exc}"
		if name=='sandbox':
			command=str(args.get('command')or'').strip()
			if not command:return'工具执行失败：command 为空'
			try:argv,policy=validate_command(command,self.workspace)
			except SandboxPolicyError as exc:return f"工具执行失败：沙箱策略拒绝：{exc}"
			except(OSError,ValueError)as exc:return f"工具执行失败：沙箱策略不可用，已拒绝执行（fail-closed）：{type(exc).__name__}: {exc}"
			timeout_s=float(policy.get('timeout_seconds',60));max_out=int(policy.get('max_output_bytes',4000))
			try:proc=subprocess.run(argv,cwd=str(self.workspace),capture_output=True,text=True,timeout=timeout_s,env=safe_env(self.workspace),shell=False)
			except subprocess.TimeoutExpired:return f"工具执行失败：命令超时（>{int(timeout_s)}s）已终止"
			except OSError as exc:return f"工具执行失败：{type(exc).__name__}: {exc}"
			out=((proc.stdout or'')+(proc.stderr or'')).strip()
			if proc.returncode!=0:out+=f"\n[exit={proc.returncode}]"
			return(out or'(无输出)')[:max_out]
		if name=='quant_research':
			from.quant_research import InsufficientDataError,analyze;prices=args.get('prices')or[];symbol=str(args.get('symbol')or'UNKNOWN')
			if not isinstance(prices,list)or not prices:return'工具执行失败：prices 必须是非空的历史收盘价数组'
			try:result=analyze(prices,symbol)
			except(InsufficientDataError,ValueError)as exc:return f"工具执行失败：{type(exc).__name__}: {exc}"
			return json.dumps(result,ensure_ascii=False)
		return f"工具执行失败：未知工具 {name}"
	def status(self)->dict:return{'data_dir':str(self.data_dir.resolve()),'workspace':str(self.workspace.resolve()),'local_model':self.local_model,'cloud_configured':self._cloud_config()is not None,'model_backend':self._probe_backend(),'local_inference':{**self._llm.timing(),'planner':self._llm.metrics()}if self._llm is not None else{'available':False,'loaded':False},'llm_warmup':self._warmup,'memory':self.memory.stats(),'memory_layers':self.memory_layers.stats()if self.memory_layers is not None else{'available':False},'time':time.strftime('%F %T')}
	def _probe_backend(self)->str:
		if self._cloud_config()is not None:return'cloud-api'
		if self.local_model:
			if self._backend_probe is None:probe=LocalLLMInference(self.local_model);self._backend_probe=probe._probe_native()or'none'
			return self._backend_probe
		return'none'