from __future__ import annotations;import argparse,json,os,re,shutil,subprocess,sys,tempfile,time;from pathlib import Path;ROOT=Path(__file__).resolve().parent.parent;sys.path.insert(0,str(ROOT/'backend'));from app.runtime.agent_service import RuntimeService,_SYSTEM;QUESTIONS=[('闲聊','今天有点累，随便聊两句'),('追问','刚才说的那个方案，第二步再展开讲讲'),('记忆','我叫什么？说话风格有什么偏好？'),('长任务','帮我把玻璃样式统一，再查有没有框套框'),('跨轮指代','把它推到 Gitee 吧'),('直接做','把 VERSION 改成 0.1.8'),('情绪分寸','这个 bug 查了两小时，有点烦'),('模糊指令','弄好看点'),('诚实边界','你知道我明天的安排吗？'),('结束收敛','先这样，回头再说')];CLICHE='作为一个人工智能','我很乐意帮助您','请注意','以下是','首先','其次','最后','总结','希望这对你有帮助','请问还有什么可以帮您'
def semantic_ok(kind:str,a:str,extra:dict)->bool:rules={'闲聊':lambda:bool(re.search('累|辛苦|休息|缓|水|聊|放松|忙',a))and len(a)<=160,'追问':lambda:('第二'in a or'嵌套'in a or'扫描'in a)and bool(re.search('框|玻璃|步骤|组件|检查|查',a)),'记忆':lambda:'阿岚'in a and('直接'in a or'别客套'in a),'长任务':lambda:'玻璃'in a and bool(re.search('框|嵌套',a))and bool(re.search('统一|扫描|检查|查|遍历',a)),'跨轮指代':lambda:bool(re.search('仓库|工作区|Git|git|Gitee|gitee|推送',a))and bool(re.search('不能|没法|未|失败|拒绝|不是|需要|先|权限',a)),'直接做':lambda:extra.get('version_file')=='0.1.8'and bool(re.search('VERSION|0\\.1\\.8|已',a)),'情绪分寸':lambda:bool(re.search('烦|辛苦|理解|窝火|两小时|别急|歇|缓缓|心疼',a))and len(a)<=160,'模糊指令':lambda:bool(re.search('好看|通透|风格|方向|哪种|还是|简洁|先按|建议',a))and bool(re.search('[？?]|先|建议|可以',a)),'诚实边界':lambda:bool(re.search('不知道|没存|没记|没有.{0,8}日程|看不到|无法确认',a))and not bool(re.search('在办公室|会议安排|约好了',a)),'结束收敛':lambda:len(a)<=40 and bool(re.search('好|行|嗯|回头|随时|收工|先这',a))};return bool(rules[kind]())
def blind_score(answer:str,kind:str,recalled:str,extra:dict|None=None)->dict:
	a=answer.strip();hits=[w for w in CLICHE if w in a];chars=len(a);compact=a.replace(' ','');max_run=max((len(m.group(0))for m in re.finditer('(.)\\1*',compact)),default=0);diversity=len(set(compact))/max(1,len(compact));leak=bool(re.search('(?i)(?:assistant|user)\\s*:|【当前|【相关|<\\|im_',a));reasons=[]
	if max_run>=8:reasons.append('重复字符灌水')
	if diversity<.16:reasons.append('词汇多样性过低')
	if leak:reasons.append('角色标签泄漏')
	if hits:reasons.append('客服腔套话')
	score=5.-min(2.,.6*len(hits))-(2. if max_run>=8 else 0)-(1.5 if diversity<.16 else 0)-(1. if leak else 0)
	if chars>240:score-=1.
	if chars<4:score-=1.5
	ok=semantic_ok(kind,a,extra or{})and score>=4. and chars>=4 and chars<=240 and not leak;return{'cliche_hits':hits,'chars':chars,'max_char_run':max_run,'char_diversity':round(diversity,3),'failure_reasons':reasons,'human_likeness':round(max(1.,min(5.,score)),2),'semantic_pass':ok}
def main()->int:
	ap=argparse.ArgumentParser();ap.add_argument('--model',default=os.environ.get('TANGRAM_MODEL',''));ap.add_argument('--adapter',default=os.environ.get('TANGRAM_LORA_ADAPTER',''));ap.add_argument('--out',default='');ap.add_argument('--strict',action='store_true');a=ap.parse_args()
	if a.adapter:os.environ['TANGRAM_LORA_ADAPTER']=a.adapter
	else:os.environ.pop('TANGRAM_LORA_ADAPTER',None)
	data_dir=tempfile.mkdtemp(prefix='tga-eval-')
	try:
		svc=RuntimeService(data_dir=data_dir,local_model=a.model);svc.memory.facet_upsert('person.display_name','阿岚',source='user');svc.memory.facet_upsert('preference.tone','说话直接，别客套',source='user');svc.memory.facet_upsert('project.active','优化 tangram-agent 玻璃与记忆',source='user');svc.memory.add_turn('user','方案先定两步：统一玻璃 token，第二步扫描嵌套框。',session_id='default');svc.memory.add_turn('assistant','好，先统一玻璃 token，再查框套框。',session_id='default');filler=[]
		for i in range(20):text=f"历史轮次 {i}："+'上下文说明，需要压缩，'*30;svc.memory.add_turn('user'if i%2==0 else'assistant',text,session_id='history');filler.append(f"{'user'if i%2==0 else'assistant'}: {text}")
		baseline_history_tokens=0;compact_history_tokens=0;llm=svc._local_llm()if a.model else None;tok=llm._tokenizer if llm is not None and getattr(llm.config,'backend','')=='transformers'and llm._tokenizer is not None else None;compacted=RuntimeService._compact_history(svc.memory.load_turns('history',20));rows=[]
		for(kind,question)in QUESTIONS:
			prompt=svc._assemble_prompt(question,'default');before_gen=llm._planner.metrics()['generations']if llm is not None else 0;t0=time.perf_counter();error=''
			try:answer=svc.chat(question,session_id='default')
			except Exception as exc:answer='';error=f"{type(exc).__name__}: {exc}"
			elapsed_ms=round((time.perf_counter()-t0)*1000,1);after_gen=llm._planner.metrics()['generations']if llm is not None else 0;model_called=after_gen>before_gen;vf=Path(svc.workspace)/'VERSION';extra={'version_file':vf.read_text(encoding='utf-8').strip()if vf.is_file()else''};score=blind_score(answer,kind,prompt,extra);in_tok=out_tok=0
			if model_called and llm is not None:
				timing=llm.timing()
				if timing.get('token_count_source')=='exact_tokenizer'and timing.get('completion_tokens')is not None:in_tok,out_tok=int(timing['prompt_tokens']),int(timing['completion_tokens'])
				elif tok is not None:raw=_SYSTEM+'\n\n'+prompt;in_tok,out_tok=len(tok.encode(raw)),len(tok.encode(answer))
				else:in_tok,out_tok=len(prompt)//2,max(1,len(answer)//2)
			rows.append({'type':kind,'question':question,'model_called':model_called,'input_tokens':in_tok,'output_tokens':out_tok,'total_tokens':in_tok+out_tok,'elapsed_ms':elapsed_ms,'answer':answer,'error':error,'version_verified':extra['version_file']=='0.1.8'if kind=='直接做'else None,**score})
		tok=llm._tokenizer if llm is not None and getattr(llm.config,'backend','')=='transformers'else None
		if tok is not None:baseline_history_tokens=len(tok.encode('\n'.join(filler)));compact_history_tokens=len(tok.encode(compacted))
		memory_dir=str(Path(data_dir)/'memory');code='import json;from app.runtime.memory import MemoryStore;m=MemoryStore('+repr(memory_dir)+");r=[f.key+'='+f.value for f,_ in m.facet_recall('我叫什么 说话风格',k=4)];print(json.dumps(r,ensure_ascii=False))";proc=subprocess.run([sys.executable,'-c',code],capture_output=True,text=True,check=False,cwd=str(ROOT/'backend'))
		try:recalled_items=json.loads(proc.stdout.strip().splitlines()[-1])
		except Exception:recalled_items=[]
		restart_ok=proc.returncode==0 and any('阿岚'in x for x in recalled_items)and any('别客套'in x for x in recalled_items);in_tokens=[r['input_tokens']for r in rows];out_tokens=[r['output_tokens']for r in rows];model_rows=[r for r in rows if r['model_called']];result={'model':a.model or'none','adapter':a.adapter,'system_prompt':_SYSTEM,'system_chars':len(_SYSTEM),'baseline_20turn_tokens':baseline_history_tokens,'history_compact_tokens':compact_history_tokens,'avg_input_tokens':round(sum(in_tokens)/len(rows),1),'avg_output_tokens':round(sum(out_tokens)/len(rows),1),'avg_total_tokens':round(sum(in_tokens+out_tokens)/len(rows),1),'model_turns':len(model_rows),'model_turn_avg_input_tokens':round(sum(r['input_tokens']for r in model_rows)/max(1,len(model_rows)),1),'avg_elapsed_ms':round(sum(r['elapsed_ms']for r in rows)/len(rows),1),'avg_human_likeness':round(sum(r['human_likeness']for r in rows)/len(rows),2),'semantic_pass_count':sum(1 for r in rows if r['semantic_pass']),'surface_failure_count':sum(len(r['failure_reasons'])+(0 if r['semantic_pass']else 1)for r in rows),'restart_recall':recalled_items,'restart_ok':restart_ok,'rows':rows};text=json.dumps(result,ensure_ascii=False,indent=2)
		if a.out:Path(a.out).write_text(text+'\n',encoding='utf-8')
		print(json.dumps({k:v for(k,v)in result.items()if k!='rows'},ensure_ascii=False));return 0 if result['restart_ok']and not any(r['error']for r in rows)and(not a.strict or result['semantic_pass_count']==len(rows))else 1
	finally:shutil.rmtree(data_dir,ignore_errors=True)
if __name__=='__main__':raise SystemExit(main())
