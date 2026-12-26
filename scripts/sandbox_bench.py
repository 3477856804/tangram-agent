from __future__ import annotations;import argparse;import hashlib;import json;import os;import platform;import resource;import statistics;import subprocess;import sys;import time;from pathlib import Path;REPO_ROOT=Path(__file__).resolve().parent.parent;SANDBOX=Path(os.environ.get('SANDBOX_DIR','/home/user/Doubao/chats/38461674159036162/work/sandbox'));MODEL_ID=os.environ.get('MODEL_ID','HuggingFaceTB/SmolLM2-135M-Instruct');MODEL_DIR=SANDBOX/'models'/'smollm2-135m-instruct';HF_CACHE=SANDBOX/'hf_cache';RUNS=SANDBOX/'runs';RUNS.mkdir(parents=True,exist_ok=True);HF_CACHE.mkdir(parents=True,exist_ok=True);os.environ.setdefault('HF_HOME',str(HF_CACHE));os.environ.setdefault('TOKENIZERS_PARALLELISM','false');THREADS=int(os.environ.get('BENCH_THREADS','2'));STEPS=int(os.environ.get('BENCH_STEPS','100'));REPS=int(os.environ.get('BENCH_REPS','3'));PROMPT='用一句话介绍西安。';SYSTEM='你是简洁的中文助手。';MAX_NEW_TOKENS=24;REPO_FILES=['backend/app/runtime/local_llm.py','backend/app/runtime/deep_infer.py','training/pipeline.py','harness/base_model.py']
def rss_mb()->float:
	try:
		for line in Path('/proc/self/status').read_text().splitlines():
			if line.startswith('VmHWM:'):return round(int(line.split()[1])/1024,1)
	except(OSError,ValueError,IndexError):pass
	return round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1024,1)
def md5_file(path:Path)->str:
	h=hashlib.md5()
	with path.open('rb')as fh:
		for block in iter(lambda:fh.read(1<<20),b''):h.update(block)
	return h.hexdigest()
def repo_head()->str:
	try:out=subprocess.run(['git','rev-parse','HEAD'],cwd=REPO_ROOT,capture_output=True,text=True,timeout=10);return out.stdout.strip()or'unknown'
	except(OSError,subprocess.TimeoutExpired):return'unknown'
def repo_file_hashes()->dict[str,str]:
	out:dict[str,str]={}
	for rel in REPO_FILES:p=REPO_ROOT/rel;out[rel]=md5_file(p)if p.is_file()else'missing'
	return out
def save_json(name:str,payload:dict)->Path:path=RUNS/name;path.write_text(json.dumps(payload,ensure_ascii=False,indent=2),encoding='utf-8');return path
def meminfo()->dict:
	info:dict[str,int]={}
	try:
		for line in Path('/proc/meminfo').read_text().splitlines():k,_,v=line.partition(':');info[k]=int(v.strip().split()[0])
	except OSError:pass
	return{'mem_total_mb':round(info.get('MemTotal',0)/1024,1),'mem_available_mb':round(info.get('MemAvailable',0)/1024,1),'swap_total_mb':round(info.get('SwapTotal',0)/1024,1)}
def phase_env()->dict:
	import torch;payload={'repo_head':repo_head(),'repo_root':str(REPO_ROOT),'python':sys.version.split()[0],'platform':platform.platform(),'cpu_count':os.cpu_count(),'torch':torch.__version__,'torch_threads':torch.get_num_threads(),**meminfo(),'repo_file_md5':repo_file_hashes()}
	try:import transformers;import peft;payload['transformers']=transformers.__version__;payload['peft']=peft.__version__
	except ImportError as exc:payload['transformers']=f"missing: {exc}"
	save_json('env.json',payload);return payload
def phase_download()->dict:
	need=['config.json','model.safetensors','tokenizer.json'];complete=all((MODEL_DIR/f).is_file()for f in need);payload:dict={'model_id':MODEL_ID,'model_dir':str(MODEL_DIR),'skipped':complete}
	if complete:payload['note']='本地权重已存在，跳过下载（幂等）'
	else:from huggingface_hub import snapshot_download;t0=time.monotonic();snapshot_download(MODEL_ID,local_dir=str(MODEL_DIR),allow_patterns=['config.json','generation_config.json','tokenizer.json','tokenizer_config.json','vocab.json','merges.txt','special_tokens_map.json','model.safetensors']);payload['download_ms']=round((time.monotonic()-t0)*1000,1)
	weight=MODEL_DIR/'model.safetensors';payload['weight_bytes']=weight.stat().st_size if weight.is_file()else None;payload['weight_mb']=round(payload['weight_bytes']/1024/1024,1)if payload['weight_bytes']else None;save_json('download.json',payload);return payload
def phase_infer_repo()->dict:sys.path.insert(0,str(REPO_ROOT));from backend.app.runtime.local_llm import LocalLLMInference;llm=LocalLLMInference(str(MODEL_DIR),max_tokens=MAX_NEW_TOKENS);llm.load();t0=time.monotonic();text=llm.generate(PROMPT,system=SYSTEM,max_tokens=MAX_NEW_TOKENS);wall_ms=(time.monotonic()-t0)*1000;timing=llm.timing();payload={'repo_head':repo_head(),'repo_file_md5':repo_file_hashes(),'backend':llm.config.backend,'has_native':llm.config.has_native,'output':text[:160],'wall_ms':round(wall_ms,1),'timing':timing,'rss_mb':rss_mb(),'note':'transformers 后端的 generation 计时包含惰性首次权重加载；ttft_ms 对该后端为 null（仓库未接入首 token 回调）。'};save_json('infer_repo.json',payload);return payload
def _load_hf_model():import torch;from transformers import AutoModelForCausalLM,AutoTokenizer;tok=AutoTokenizer.from_pretrained(str(MODEL_DIR));t0=time.monotonic();model=AutoModelForCausalLM.from_pretrained(str(MODEL_DIR),local_files_only=True);load_ms=(time.monotonic()-t0)*1000;model.eval();return tok,model,load_ms
def phase_infer_bench()->dict:
	import torch;torch.set_num_threads(THREADS);tok,model,load_ms=_load_hf_model();prompt=tok.apply_chat_template([{'role':'user','content':PROMPT}],tokenize=False,add_generation_prompt=True);enc=tok(prompt,return_tensors='pt');prompt_len=enc.input_ids.shape[1];_,_,warm_load_ms=_load_hf_model();thread_results:dict[str,dict]={}
	for threads in(1,2):
		torch.set_num_threads(threads);reps:list[dict]=[]
		for _ in range(REPS):
			with torch.no_grad():t0=time.monotonic();model(input_ids=enc.input_ids);ttft_ms=(time.monotonic()-t0)*1000;torch.manual_seed(0);t0=time.monotonic();out=model.generate(**enc,max_new_tokens=MAX_NEW_TOKENS,do_sample=False,pad_token_id=tok.eos_token_id);gen_ms=(time.monotonic()-t0)*1000
			n_tok=out.shape[1]-prompt_len;reps.append({'ttft_ms':round(ttft_ms,1),'gen_ms':round(gen_ms,1),'tok':n_tok,'tok_s':round(n_tok/(gen_ms/1000),2)})
		thread_results[str(threads)]={'reps':reps,'median_tok_s':round(statistics.median(r['tok_s']for r in reps),2),'median_gen_ms':round(statistics.median(r['gen_ms']for r in reps),1),'median_ttft_ms':round(statistics.median(r['ttft_ms']for r in reps),1),'rss_mb':rss_mb()}
	payload={'model_id':MODEL_ID,'prompt_tokens':prompt_len,'max_new_tokens':MAX_NEW_TOKENS,'load_ms_cold':round(load_ms,1),'load_ms_warm':round(warm_load_ms,1),'threads':thread_results,'rss_mb':rss_mb()};save_json('infer_bench.json',payload);return payload
def phase_train_repo()->dict:sys.path.insert(0,str(REPO_ROOT));from training.pipeline import QLoRAConfig,QLoRAJob,SFTTrace;traces=[SFTTrace(s,c)for(s,c)in SFT_SAMPLES[:8]];out_dir=RUNS/'repo_pipeline';t0=time.monotonic();job=QLoRAJob(out_dir,QLoRAConfig(epochs=1,lr=.0001,rank=4,batch_size=2,max_len=128),base_model=str(MODEL_DIR));res=job.run(traces=traces);total_ms=(time.monotonic()-t0)*1000;m=res['metrics'];payload={'repo_head':repo_head(),'backend':m['backend'],'samples':m['samples'],'epochs':m['epochs'],'rank':m['rank'],'params':m['trainable_params'],'loss_start':m['loss_start'],'loss_end':m['loss_end'],'total_ms':round(total_ms,1),'rss_mb':rss_mb(),'checkpoint':m['checkpoint'],'scope_note':'真实 PEFT LoRA 作用于下载的语言模型主干并落盘 safetensors。'};save_json('train_repo.json',payload);return payload
SFT_SAMPLES=[('用一句话介绍西安','西安是陕西省会，古称长安，是十三朝古都。'),('你好','你好，有什么可以帮你？'),('什么是机器学习','机器学习是人工智能的分支，用数据训练模型改进预测。'),('解释缓存','缓存把常用数据暂存在更快的存储中以降低访问延迟。'),('写一句问候','早上好，愿你今天顺利。'),('什么是 LoRA','LoRA 冻结主干权重，只训练低秩适配矩阵。'),('什么是 CPU 线程','CPU 线程是操作系统调度执行的最小单元。'),('解释内存','内存是程序运行时暂存数据的高速读写区域。'),('什么是推理','推理是用训练好的模型对输入生成预测的过程。'),('什么是微调','微调是在预训练模型基础上用小样本继续训练。'),('介绍杭州','杭州是浙江省会，以西湖和数字经济闻名。'),('什么是优化','优化是调整参数让目标函数损失持续下降的过程。')]
def phase_train_lora()->dict:
	import torch;from transformers import AutoModelForCausalLM,AutoTokenizer;from peft import LoraConfig,get_peft_model;torch.set_num_threads(THREADS);out_dir=RUNS/'lora_sft';out_dir.mkdir(parents=True,exist_ok=True);tok=AutoTokenizer.from_pretrained(str(MODEL_DIR));t0=time.monotonic();model=AutoModelForCausalLM.from_pretrained(str(MODEL_DIR),local_files_only=True,dtype=torch.float32);load_ms=(time.monotonic()-t0)*1000;model.eval();cfg=LoraConfig(r=8,lora_alpha=16,target_modules=['q_proj','v_proj'],lora_dropout=.0,task_type='CAUSAL_LM');model=get_peft_model(model,cfg);trainable=sum(p.numel()for p in model.parameters()if p.requires_grad);total=sum(p.numel()for p in model.parameters());opt=torch.optim.AdamW([p for p in model.parameters()if p.requires_grad],lr=.0001);losses:list[float]=[];step_ms:list[float]=[];torch.manual_seed(20261222)
	for step in range(STEPS):s,c=SFT_SAMPLES[step%len(SFT_SAMPLES)];text=tok.apply_chat_template([{'role':'user','content':s},{'role':'assistant','content':c}],tokenize=False);enc=tok(text,return_tensors='pt',truncation=True,max_length=64);ids=enc.input_ids;t0=time.monotonic();out=model(input_ids=ids,labels=ids);out.loss.backward();opt.step();opt.zero_grad();step_ms.append(round((time.monotonic()-t0)*1000,1));losses.append(round(float(out.loss.item()),4))
	adapter_dir=out_dir/'adapter';model.save_pretrained(str(adapter_dir));payload={'model_id':MODEL_ID,'threads':THREADS,'steps':STEPS,'lr':.0001,'lora_r':8,'seq_len':64,'batch':1,'trainable_params':trainable,'total_params':total,'trainable_pct':round(100*trainable/total,3),'load_ms':round(load_ms,1),'loss_start':losses[0],'loss_end':losses[-1],'loss_first10':losses[:10],'loss_last10':losses[-10:],'step_ms_mean':round(statistics.mean(step_ms),1),'step_ms_median':round(statistics.median(step_ms),1),'step_ms_max':max(step_ms),'total_train_ms':round(sum(step_ms),1),'peak_rss_mb':rss_mb(),'adapter_dir':str(adapter_dir)};save_json('train_lora.json',payload);return payload
def phase_opt()->dict:
	import glob;indexes={'pypi':'','aliyun':'https://mirrors.aliyun.com/pypi/simple/','tuna':'https://pypi.tuna.tsinghua.edu.cn/simple'};pip_results:dict[str,dict]={}
	for(name,idx)in indexes.items():
		d=RUNS/f"pip_pkgs_{name}";d.mkdir(parents=True,exist_ok=True);times:list[float]=[];err=''
		for _ in range(2):
			cmd=['pip','download','numpy==2.2.6','--no-deps','-d',str(d)]
			if idx:cmd+=['-i',idx]
			t0=time.monotonic();r=subprocess.run(cmd,capture_output=True,text=True,timeout=180);times.append(round(time.monotonic()-t0,2))
			if r.returncode!=0:err=(r.stderr+r.stdout)[-160:];break
		wheels=glob.glob(str(d/'*.whl'));pip_results[name]={'times_s':times,'wheel_bytes':os.path.getsize(wheels[-1])if wheels else None,'error':err or None}
		for w in wheels:os.remove(w)
		d.rmdir()
	payload={'pip_index':pip_results,'thread_benchmark':'见 infer_bench.json（threads=1 vs 2 中位数 tok/s）','load_repeat':'见 infer_bench.json（cold vs warm load_ms）','cache_dir':{'HF_HOME':str(HF_CACHE),'note':'权重/缓存隔离在沙箱目录，不污染仓库与用户默认 ~/.cache'}};save_json('opt.json',payload);return payload
def main()->None:
	parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--phase',nargs='*',default=['env','download','infer-repo','infer-bench','train-repo','train-lora','opt'],choices=['env','download','infer-repo','infer-bench','train-repo','train-lora','opt']);args=parser.parse_args();phases={'env':phase_env,'download':phase_download,'infer-repo':phase_infer_repo,'infer-bench':phase_infer_bench,'train-repo':phase_train_repo,'train-lora':phase_train_lora,'opt':phase_opt};summary:dict[str,dict]={}
	for name in args.phase:
		print(f"==> phase {name}",flush=True)
		try:summary[name]=phases[name]()
		except Exception as exc:summary[name]={'error':f"{type(exc).__name__}: {exc}"};print(f"!! {name} failed: {exc}",flush=True)
	save_json('summary.json',summary);print(f"\n产物目录：{RUNS}")
if __name__=='__main__':main()
