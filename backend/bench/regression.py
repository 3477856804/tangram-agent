from __future__ import annotations;import json;import os;import subprocess;import sys;import tempfile;from pathlib import Path;_HERE=Path(__file__).resolve().parent;_BACKEND=_HERE.parent;_REPO_ROOT=_BACKEND.parent
for _p in(str(_BACKEND),str(_REPO_ROOT)):
	if _p not in sys.path:sys.path.insert(0,_p)
from app.runtime.agent_service import RuntimeNotConfigured,RuntimeService;from app.runtime import cloud_sync,knowledge_ingest;from app.runtime.plugin_runtime import PluginRuntime,ToolError;from app.sandbox import SandboxPolicyError,validate_command;FAILURES:list[str]=[]
def check(name:str,condition:bool,detail:str='')->None:
	if condition:print(f"PASS  {name}")
	else:FAILURES.append(f"{name}: {detail}");print(f"FAIL  {name}  {detail}")
def test_status_shape()->None:svc=RuntimeService(data_dir=tempfile.mkdtemp(prefix='tga-reg-'));status=svc.status();expected={'data_dir','workspace','local_model','cloud_configured','model_backend','local_inference','llm_warmup','memory','memory_layers','time'};check('status-keys',expected<=set(status),f"missing: {expected-set(status)}");check('status-memory-shape',{'turns','core','turns_bytes','data_dir'}<=set(status['memory']));check('status-local-inference-shape',set(status['local_inference'])>={'available','loaded'})
def test_memory_roundtrip()->None:svc=RuntimeService(data_dir=tempfile.mkdtemp(prefix='tga-reg-mem-'));svc.memory.add_turn('user','记得讨论 tangram 向量检索方案','default');svc.memory.add_turn('assistant','已记录 tangram 检索要点','default');turns=svc.memory.load_turns(limit=100);check('memory-turns-count',len(turns)==2,f"got {len(turns)}");scored=svc.memory.nearest_neighbors('tangram 检索',k=2);check('memory-recall-hit',len(scored)>=1 and scored[0][1]>.0,f"scores={[s for(_,s)in scored]}");svc.memory.clear();check('memory-clear',len(svc.memory.load_turns(limit=100))==0);fresh=RuntimeService(data_dir=tempfile.mkdtemp(prefix='tga-reg-corrupt-'));fresh.memory.turns_path.write_text('{"id":"a","role":"user","text":"ok entry"}\n{broken json}\n',encoding='utf-8');loaded=fresh.memory.load_turns(limit=100);check('memory-corrupt-skipped',len(loaded)==1 and loaded[0].text=='ok entry')
def test_chunk_invariants()->None:text='段落：中英文混排切块测试，'*120;pieces=knowledge_ingest.chunk(text,max_chars=600,overlap=80);check('chunk-nonempty',len(pieces)>0);check('chunk-max-len',all(len(p)<=600 for p in pieces),f"max={max((len(p)for p in pieces),default=0)}");check('chunk-empty',knowledge_ingest.chunk('')==[]);check('chunk-whitespace',knowledge_ingest.chunk('   \n  ')==[])
def test_plugin_roundtrip()->None:
	rt=PluginRuntime(max_concurrency=2);manifest={'id':'echo-demo','name':'Echo Demo','version':'1.0.0','permissions':{'shell':False,'http_hosts':[]},'tier':'T2','caps':['demo'],'tools':[{'name':'say','type':'prompt','prompt':'said: {text}'}]};rt._handle_sync('register',{'id':1,'plugin':manifest});listed=rt._handle_sync('list',{'id':2});check('plugin-listed',len(listed['plugins'])==1);check('plugin-tool',listed['plugins'][0]['tools'][0]['name']=='say')
	try:rt._handle_sync('register',{'id':3,'plugin':manifest});check('plugin-duplicate-rejected',False)
	except ToolError as exc:check('plugin-duplicate-rejected',exc.code=='plugin_exists')
def test_cloud_roundtrip()->None:
	src=Path(tempfile.mkdtemp(prefix='tga-reg-cloud-'));body='tangram 云同步本地往返内容。'*40
	for i in range(5):(src/f"f-{i}.txt").write_text(body,encoding='utf-8')
	key=os.urandom(cloud_sync.SYNC_KEY_BYTES);archive,files,source_bytes=cloud_sync._archive_dir(src,100,1024*1024);blob=cloud_sync._pack_blob(archive,key);plain=cloud_sync._unpack_blob(blob,key);dst=Path(tempfile.mkdtemp(prefix='tga-reg-cloud-dst-'));out_files,out_bytes=cloud_sync._safe_extract(plain,dst,100,1024*1024);check('cloud-files',out_files==5==files,f"files={out_files}");check('cloud-bytes',out_bytes==source_bytes,f"out={out_bytes} source={source_bytes}")
def test_sandbox_policy()->None:
	ws=Path(tempfile.mkdtemp(prefix='tga-reg-sandbox-'));argv,policy=validate_command('echo hello-tga',ws);check('sandbox-whitelist',argv[0].endswith('echo')and'hello-tga'in argv)
	try:validate_command('shutdown -h now',ws);check('sandbox-deny',False)
	except SandboxPolicyError:check('sandbox-deny',True)
	try:validate_command('rm -rf /',ws);check('sandbox-not-whitelisted',False)
	except SandboxPolicyError:check('sandbox-not-whitelisted',True)
def test_protocol_handle_request()->None:svc=RuntimeService(data_dir=tempfile.mkdtemp(prefix='tga-reg-req-'));from main import handle_request;resp=handle_request(svc,json.dumps({'id':1,'method':'status'}));check('req-status-ok',resp['ok']is True and'result'in resp);resp=handle_request(svc,json.dumps({'id':2,'method':'nope'}));check('req-unknown',resp['ok']is False);resp=handle_request(svc,'not-json');check('req-bad-json',resp['ok']is False);resp=handle_request(svc,json.dumps({'id':3,'method':'memory'}));check('req-memory-shape',resp['ok']is True and{'recent','nearest','core'}<=set(resp['result']))
def test_memory_facets_and_restart()->None:
	from app.runtime.memory import MemoryStore;d=tempfile.mkdtemp(prefix='tga-reg-facet-');m=MemoryStore(Path(d)/'memory');m.facet_upsert('person.display_name','阿岚',source='user');m.facet_upsert('preference.tone','说话直接，别客套',source='user');m.facet_propose('habit.workflow','先跑测试再改',evidence='user said')
	try:m.facet_upsert('secret.token','sk-'+'A'*24);check('facet-secret-rejected',False)
	except ValueError:check('facet-secret-rejected',True)
	check('facet-propose-not-recalled',not any(f.key=='habit.workflow'for(f,_)in m.facet_recall('习惯')));check('facet-approve',m.facet_approve('habit.workflow'));check('facet-forget',m.facet_forget('habit.workflow'));code=f"from app.runtime.memory import MemoryStore;m=MemoryStore({str(Path(d)/'memory')!r});print(m.recall_text('我叫什么 说话风格', k=2));print('STATS', m.stats())";proc=subprocess.run([sys.executable,'-c',code],capture_output=True,text=True,check=False,cwd=str(_BACKEND));check('facet-cross-process-recall',proc.returncode==0 and'阿岚'in proc.stdout and'别客套'in proc.stdout,proc.stdout+proc.stderr)
def test_prompt_compaction()->None:from app.runtime.agent_service import RuntimeService;from app.runtime.deep_infer import estimate_tokens;raw='\n'.join(f"{'user'if i%2==0 else'assistant'}: 第{i}轮"+'上下文说明，需要压缩，'*30 for i in range(40));entries=[type('E',(),{'role':'user'if i%2==0 else'assistant','text':f"第{i}轮"+'上下文说明，需要压缩，'*30})()for i in range(40)];compact=RuntimeService._compact_history(entries);check('prompt-compact-smaller',estimate_tokens(compact)<estimate_tokens(raw)*.7,f"raw={estimate_tokens(raw)} compact={estimate_tokens(compact)}");check('prompt-compact-keeps-recent','第39轮'in compact)
def test_relay_crypto()->None:
	from im import relay_crypto as rc;a=rc.generate_identity();b=rc.generate_identity();sa=rc.derive_session(a['private_key'],b['public_key'],a['connect_code']);sb=rc.derive_session(b['private_key'],a['public_key'],a['connect_code']);check('relay-session-agreed',sa==sb and len(sa)==32);packet=rc.encrypt(sa,b'hello tangram',aad=b'relay-v1');check('relay-roundtrip',rc.decrypt(sb,packet,aad=b'relay-v1')==b'hello tangram')
	try:rc.decrypt(rc.derive_session(a['private_key'],b['public_key'],'0'*64),packet,aad=b'relay-v1');check('relay-wrong-code-rejected',False)
	except rc.RelayCryptoError:check('relay-wrong-code-rejected',True)
def test_tool_intent_and_fs_guard()->None:
	from app.runtime.local_llm import LocalLLMInference
	with tempfile.TemporaryDirectory()as d:svc=RuntimeService(data_dir=d);svc.memory.facet_upsert('person.display_name','阿岚');svc.memory.facet_upsert('preference.tone','说话直接，别客套');who=svc.chat('我叫什么？说话风格有什么偏好？');check('tool-intent-memory-zero-token','阿岚'in who and'别客套'in who,who);(svc.workspace/'VERSION').write_text('0.1.9\n');msg=svc.chat('把 VERSION 改成 0.1.8');check('tool-intent-file-write',(svc.workspace/'VERSION').read_text()=='0.1.8'and'0.1.8'in msg,msg);sched=svc.chat('你知道我明天的安排吗？');check('tool-intent-schedule-honest','不知道'in sched,sched);push=svc.chat('把它推到 Gitee 吧');check('tool-intent-push-no-git-honest','还没关联 Git'in push,push);svc.memory.add_turn('user','普通无指代问题',session_id='s1');check('prompt-no-self-recall',svc._assemble_prompt('普通无指代问题','s1')=='普通无指代问题');check('exec-write-ok','已写入'in svc.exec_tool('write_file',{'path':'a/b.txt','content':'hello'}));check('exec-read-ok',svc.exec_tool('read_file',{'path':'a/b.txt'})=='hello');outside=Path(d)/'outside.txt';check('exec-traversal-rejected','失败'in svc.exec_tool('write_file',{'path':'../outside.txt','content':'x'})and not outside.exists())
	fenced=LocalLLMInference._clean_output('```json\n{"message":"你好，我是阿岚"}\n```');check('clean-fenced-json-not-empty','阿岚'in fenced and'```'not in fenced,fenced);prefixed=LocalLLMInference._clean_output('assistant: 直接说结论。\nuser: 下一句话');check('clean-role-prefix-stripped',prefixed.startswith('直接说结论')and'user:'not in prefixed,prefixed)
def test_code_exec_sandbox_limits()->None:
	from im import brain;old_allow=os.environ.pop('TANGRAM_ALLOW_CODE_EXEC',None);old_data=os.environ.get('TANGRAM_DATA')
	try:
		with tempfile.TemporaryDirectory()as d:os.environ['TANGRAM_DATA']=d;blocked=brain.try_exec('帮我跑一下\n```python\nprint(6*7)\n```');check('code-exec-default-denied',blocked is not None and'默认关闭'in blocked,str(blocked));os.environ['TANGRAM_ALLOW_CODE_EXEC']='1';out=brain.try_exec('运行\n```python\nprint(6*7)\n```');check('code-exec-real-subprocess',out is not None and'退出码 0'in out and'42'in out,str(out))
	finally:
		if old_allow is not None:os.environ['TANGRAM_ALLOW_CODE_EXEC']=old_allow
		else:os.environ.pop('TANGRAM_ALLOW_CODE_EXEC',None)
		if old_data is not None:os.environ['TANGRAM_DATA']=old_data
		else:os.environ.pop('TANGRAM_DATA',None)
def test_adapter_fingerprint_guard()->None:
	from training.pipeline import load_adapter,TrainingError;from training.lora_sft import base_fingerprint as fp2
	with tempfile.TemporaryDirectory()as d:
		root=Path(d);(root/'config.json').write_text('{"model_type":"qwen2"}');(root/'model.safetensors').write_bytes(b'abc');fp=fp2(root);check('base-fingerprint-consistent',len(fp)==64);bad=root/'bad_adapter';bad.mkdir();(bad/'adapter_config.json').write_text('{}')
		try:load_adapter(bad);check('load-adapter-missing-weights-rejected',False)
		except TrainingError:check('load-adapter-missing-weights-rejected',True)
def test_voice_vad_and_bargein()->None:
	import numpy as np;from voice.realtime import VadStream,VadConfig,PriorityFrameQueue,InterruptFrame,ControlFrame,DataFrame,is_backchannel,clean_for_speech,SentenceSplitter,RealtimeVoiceSession;cfg=VadConfig(start_secs=.08,stop_secs=.3,barge_in_secs=.16);v=VadStream(cfg);t=np.arange(160,dtype=np.float32);tone=(np.sin(2*np.pi*220*t/16000)*9000).astype(np.int16).tobytes();sil=b'\x00\x00'*320;v.feed(sil*10);starts=ends=0;utts=[]
	for _ in range(60):
		for(k,p)in v.feed(tone):
			if k=='start':starts+=1;utts.append(p)
	for _ in range(25):
		for(k,p)in v.feed(sil):
			if k=='end':ends+=1;utts.append(p)
	check('voice-vad-start-end',starts==1 and ends==1,f"starts={starts} ends={ends}");expected_min=int(16000*.3)*2;check('voice-vad-preroll-kept',len(utts[-1])>=expected_min+int(16000*.25)*2,f"bytes={len(utts[-1])}");vb=VadStream(cfg);bo_events=[]
	for _ in range(10):bo_events+=vb.feed(tone,bot_speaking=True)
	for _ in range(10):bo_events+=vb.feed(tone,bot_speaking=True)
	kinds=[k for(k,_)in bo_events];check('voice-vad-bargein-emitted','barge_in'in kinds,f"kinds={kinds}");vs=VadStream(VadConfig())
	for _ in range(10):
		for(k,_p)in vs.feed(tone,bot_speaking=True):
			if k=='barge_in':check('voice-vad-short-noise-no-bargein',False,'short noise triggered')
	check('voice-vad-short-noise-no-bargein',True);q=PriorityFrameQueue();q.put(DataFrame('a'));q.put(DataFrame('b'));q.put(ControlFrame('c'));q.put(InterruptFrame('stop'));q.put(DataFrame('d'));check('voice-priority-queue-order',[q.get(1)for _ in range(3)][0].reason=='stop','order failed');q2=PriorityFrameQueue();q2.put(DataFrame(1));q2.put(ControlFrame('k'));q2.put(DataFrame(2));check('voice-priority-drain-data',q2.drain_data()==2 and q2.qsize()==1,'drain failed');check('voice-backchannel-filter',is_backchannel('嗯。')and is_backchannel('好')and not is_backchannel('等一下别说'));cleaned=clean_for_speech('**你好**```python\nprint(1)\n```[链接](https://a.b/c) \U0001F600\n1. 结束');check('voice-clean-markdown','**'not in cleaned and'```'not in cleaned and'\U0001F600'not in cleaned and'print'not in cleaned and'链接'in cleaned,f"cleaned={cleaned}");sp=SentenceSplitter(min_soft=8);parts=sp.feed('今天天气真不错，我们出去走走吧。第二句来了！');parts+=sp.flush();check('voice-sentence-split',len(parts)==2 and parts[0].startswith('今天'),f"parts={parts}");check('voice-pcm-wav',pcm_len_ok())
def pcm_len_ok()->bool:from voice.realtime import pcm16_to_wav;w=pcm16_to_wav(b'\x01\x00'*160);return len(w)==44+320 and w[:4]==b'RIFF'
def test_voice_session_interrupt_no_audio()->None:
	import time,threading;from voice.realtime import RealtimeVoiceSession;llm_tokens=[0];tts_started=threading.Event()
	def fake_llm(text,cancel):
		for i in range(200):
			if cancel.is_set():return
			llm_tokens[0]+=1;yield f"第{i}句比较长用来测试中途打断是否立即停止后续音频输出。";time.sleep(.004)
	def fake_tts(t,v):tts_started.set();time.sleep(.06);return b'RIFFfake-mp3-bytes'
	s=RealtimeVoiceSession(asr=lambda pcm:'你好',llm=fake_llm,tts=fake_tts);th=s.submit_async('给我讲一个很长的故事');tts_started.wait(timeout=5);deadline=time.time()+5
	while s.state!='speaking'and time.time()<deadline:time.sleep(.002)
	ev=s.interrupt('test_barge_in');th.join(timeout=5);rest=[]
	while True:
		try:
			e=s.events.get_nowait()
			if e['type']=='interrupted':rest=[];continue
			if e['type']in('audio','turn_end'):rest.append(e)
		except Exception:break
	audio_after=[e for e in rest if e['type']=='audio'];turn_ends=[e for e in rest if e['type']=='turn_end'];check('voice-session-interrupt-join',not th.is_alive(),'thread still alive');check('voice-session-interrupt-flag',ev['was_busy']and s.state=='listening'and turn_ends and turn_ends[-1]['cancelled'],f"ev={ev} turns={turn_ends}");check('voice-session-zero-audio-after-interrupt',len(audio_after)==0,f"after={len(audio_after)} tokens={llm_tokens[0]}")
def main()->int:
	test_status_shape();test_memory_roundtrip();test_memory_facets_and_restart();test_chunk_invariants();test_prompt_compaction();test_plugin_roundtrip();test_cloud_roundtrip();test_sandbox_policy();test_protocol_handle_request();test_relay_crypto();test_tool_intent_and_fs_guard();test_code_exec_sandbox_limits();test_adapter_fingerprint_guard();test_voice_vad_and_bargein();test_voice_session_interrupt_no_audio()
	if FAILURES:
		print('\nREGRESSION FAILED:')
		for failure in FAILURES:print(f"  - {failure}")
		return 1
	print('\nREGRESSION OK');return 0
if __name__=='__main__':raise SystemExit(main())
