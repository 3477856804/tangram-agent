from __future__ import annotations;import cProfile;import io;import json;import os;import statistics;import subprocess;import sys;import tempfile;import time;from pathlib import Path;from typing import Any,Callable;_HERE=Path(__file__).resolve().parent;_BACKEND=_HERE.parent;_REPO_ROOT=_BACKEND.parent
for _p in(str(_BACKEND),str(_REPO_ROOT)):
	if _p not in sys.path:sys.path.insert(0,_p)
from app.runtime.agent_service import RuntimeNotConfigured,RuntimeService;from app.runtime import cloud_sync,knowledge_ingest;from app.runtime.plugin_runtime import PluginRuntime
def _make_service()->RuntimeService:return RuntimeService(data_dir=tempfile.mkdtemp(prefix='tga-bench-svc-'))
def _seed_turns(svc:RuntimeService,turns:int)->None:
	for i in range(turns):svc.memory.add_turn('user',f"第 {i} 轮用户消息：tangram agent 项目的记忆检索需要覆盖中英文混排与标点切分",session_id='default');svc.memory.add_turn('assistant',f"第 {i} 轮助手回复：已记录相关要点并保持上下文连贯，便于后续召回",session_id='default')
def _time_runs(fn:Callable[[],Any],runs:int)->dict[str,float]:
	samples:list[float]=[]
	for _ in range(runs):started=time.perf_counter();fn();samples.append((time.perf_counter()-started)*1e3)
	return{'runs':runs,'mean_ms':round(statistics.fmean(samples),3),'median_ms':round(statistics.median(samples),3),'min_ms':round(min(samples),3),'max_ms':round(max(samples),3)}
def bench_status_boot()->dict[str,Any]:started=time.perf_counter();svc=_make_service();svc.status();inproc_ms=(time.perf_counter()-started)*1e3;proc_started=time.perf_counter();proc=subprocess.run([sys.executable,str(_BACKEND/'main.py'),'--status'],capture_output=True,text=True,cwd=str(_REPO_ROOT),check=True);subprocess_ms=(time.perf_counter()-proc_started)*1e3;payload=json.loads(proc.stdout);return{'inproc_construct_status_ms':round(inproc_ms,3),'subprocess_status_ms':round(subprocess_ms,3),'status_keys':sorted(payload.keys())}
def bench_chat_assembly(runs:int=30)->dict[str,Any]:
	svc=_make_service();_seed_turns(svc,12)
	def once()->None:
		try:svc.chat('帮我检索一下之前关于 tangram 项目的记忆要点与上下文',session_id='default')
		except RuntimeNotConfigured:pass
	result=_time_runs(once,runs);result['memory_turns_after']=len(svc.memory.load_turns(limit=100000));return result
def bench_ingest_chunk(paragraphs:int=5000)->dict[str,Any]:
	blocks:list[str]=[]
	for i in range(paragraphs):repeated='tangram agent 知识入库管线需要覆盖中英文混排、句末标点切分与长句硬切。';blocks.append(f"段落 {i}：{repeated}"*(1+i%3))
	text='\n'.join(blocks);chunk_result=_time_runs(lambda:knowledge_ingest.chunk(text,600,80),runs=5);tmp=Path(tempfile.mkdtemp(prefix='tga-bench-ingest-'));sample=tmp/'sample.txt';sample.write_text(text[:200000],encoding='utf-8');extract_result=_time_runs(lambda:knowledge_ingest.extract(sample),runs=5);return{'paragraphs':paragraphs,'text_chars':len(text),'chunk':chunk_result,'extract_text':extract_result}
def _manifest(plugin_id:str,index:int)->dict[str,Any]:return{'id':plugin_id,'name':f"Plugin {index}",'version':'1.0.0','permissions':{'shell':False,'http_hosts':['example.com']},'tier':'T2','caps':['demo'],'tools':[{'name':f"tool_{index}_a",'type':'prompt','description':'demo prompt tool','prompt':f"echo: {{text}} {plugin_id}"},{'name':f"tool_{index}_b",'type':'prompt','description':'demo prompt tool','prompt':f"reply: {{input}} {plugin_id}"}]}
def bench_plugin_registry(count:int=200)->dict[str,Any]:
	manifests=[_manifest(f"plugin-{i}",i)for i in range(count)]
	def register_all()->PluginRuntime:
		rt=PluginRuntime(max_concurrency=4)
		for(i,manifest)in enumerate(manifests):rt._handle_sync('register',{'id':i,'plugin':manifest})
		return rt
	register_result=_time_runs(register_all,runs=3);listed=register_all()._handle_sync('list',{'id':0});return{'plugins':count,'register_loop':register_result,'listed_plugins':len(listed['plugins'])}
def bench_plugin_directory(count:int=200)->dict[str,Any]:
	rt=PluginRuntime(max_concurrency=4);root=Path(tempfile.mkdtemp(prefix='tga-bench-plugindir-'))
	for i in range(count):manifest=_manifest(f"plugin-{i}",i);(root/f"plugin-{i}.json").write_text(json.dumps(manifest,ensure_ascii=False),encoding='utf-8')
	first=_time_runs(lambda:rt.load_directory(root),runs=3);second=_time_runs(lambda:rt.load_directory(root),runs=10);listed=rt._handle_sync('list',{'id':0});return{'plugins':count,'first_scan':first,'cached_scan':second,'listed_plugins':len(listed['plugins'])}
def bench_cloud_roundtrip_local(files:int=30,file_chars:int=2048)->dict[str,Any]:
	src=Path(tempfile.mkdtemp(prefix='tga-bench-cloud-src-'));body='tangram 云同步本地往返：打包、AES-GCM 加密、解密、安全解包。'*(file_chars//22+1)
	for i in range(files):(src/f"file-{i}.txt").write_text(body,encoding='utf-8')
	dst=Path(tempfile.mkdtemp(prefix='tga-bench-cloud-dst-'));key=os.urandom(cloud_sync.SYNC_KEY_BYTES)
	def roundtrip()->None:
		archive,file_count,source_bytes=cloud_sync._archive_dir(src,5000,256*1024*1024);blob=cloud_sync._pack_blob(archive,key);plain=cloud_sync._unpack_blob(blob,key);cloud_sync._safe_extract(plain,dst,5000,256*1024*1024)
		if file_count!=files or source_bytes==0:raise AssertionError('cloud roundtrip file accounting mismatch')
	result=_time_runs(roundtrip,runs=5);result['files']=files;result['source_bytes']=len(body)*files;return result
def bench_memory_recall(entries:int=1000,runs:int=20)->dict[str,Any]:
	svc=_make_service();_seed_turns(svc,entries//2)
	def once()->None:svc.memory.nearest_neighbors('tangram 项目 记忆 检索 要点',k=4)
	result=_time_runs(once,runs);result['stored_turns']=len(svc.memory.load_turns(limit=100000));return result
def bench_history_assembly(entries:int=1000,runs:int=10)->dict[str,Any]:
	svc=_make_service();_seed_turns(svc,entries//2)
	def once()->None:
		try:svc.chat('tangram 项目历史记忆要点检索与上下文装配',session_id='default')
		except RuntimeNotConfigured:pass
	result=_time_runs(once,runs);result['stored_turns']=len(svc.memory.load_turns(limit=100000));return result
def profile_scenarios()->dict[str,Any]:
	svc=_make_service();_seed_turns(svc,12);profiler=cProfile.Profile();profiler.enable()
	for _ in range(5):
		try:svc.chat('tangram 项目记忆要点检索',session_id='default')
		except RuntimeNotConfigured:pass
	knowledge_ingest.chunk('段落：中英文混排切块测试。'*400,600,80);rt=PluginRuntime(max_concurrency=4)
	for i in range(40):rt._handle_sync('register',{'id':i,'plugin':_manifest(f"plugin-{i}",i)})
	svc.memory.nearest_neighbors('tangram 记忆检索',k=4);profiler.disable();stream=io.StringIO();stats=profiler.getstats();rows:list[dict[str,Any]]=[]
	for stat in stats:
		code=stat.code
		if not hasattr(code,'co_name'):continue
		rows.append({'function':f"{code.co_filename.rsplit('/',1)[-1]}:{code.co_name}",'ncalls':stat.callcount,'tottime_ms':round(stat.totaltime*1e3,3),'cumtime_ms':round((stat.totaltime+stat.inlinetime)*1e3,3)})
	rows.sort(key=lambda r:r['cumtime_ms'],reverse=True);return{'top_cumtime':rows[:25]}
def run_all()->dict[str,Any]:return{'status_boot':bench_status_boot(),'chat_assembly':bench_chat_assembly(),'history_assembly_1000':bench_history_assembly(),'ingest_chunk':bench_ingest_chunk(),'plugin_registry':bench_plugin_registry(),'plugin_directory':bench_plugin_directory(),'cloud_roundtrip_local':bench_cloud_roundtrip_local(),'memory_recall':bench_memory_recall(),'profile':profile_scenarios()}
def _print_table(results:dict[str,Any])->None:
	print('\n=== Tangram backend performance benchmark ===');flat=[('status_boot.inproc',results['status_boot']['inproc_construct_status_ms']),('status_boot.subprocess',results['status_boot']['subprocess_status_ms']),('chat_assembly',results['chat_assembly']['mean_ms']),('history_assembly_1000',results['history_assembly_1000']['mean_ms']),('ingest_chunk.chunk',results['ingest_chunk']['chunk']['mean_ms']),('ingest_chunk.extract_text',results['ingest_chunk']['extract_text']['mean_ms']),('plugin_registry.register_loop',results['plugin_registry']['register_loop']['mean_ms']),('plugin_directory.first_scan',results['plugin_directory']['first_scan']['mean_ms']),('plugin_directory.cached_scan',results['plugin_directory']['cached_scan']['mean_ms']),('cloud_roundtrip_local',results['cloud_roundtrip_local']['mean_ms']),('memory_recall_1000',results['memory_recall']['mean_ms'])]
	for(name,ms)in flat:print(f"{name:38s} {ms:10.3f} ms")
def main(argv:list[str]|None=None)->int:results=run_all();_print_table(results);out=Path(_HERE/'results.json');out.write_text(json.dumps(results,ensure_ascii=False,indent=2),encoding='utf-8');print(f"\nJSON results: {out}");return 0
if __name__=='__main__':raise SystemExit(main())
