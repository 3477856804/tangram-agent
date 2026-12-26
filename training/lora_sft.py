import argparse,hashlib,json,os,random,resource,time,zipfile;from pathlib import Path;import torch;import torch.nn.functional as F;from peft import LoraConfig,get_peft_model;from transformers import AutoModelForCausalLM,AutoTokenizer;DEFAULT_SYSTEM='你是用户的私人助手。用一两句自然中文直接回答，别客套；不知道就直说，不编造，不复述标签。'
def _rss():
	try:
		for line in Path('/proc/self/status').read_text().splitlines():
			if line.startswith('VmHWM:'):return round(int(line.split()[1])/1024,1)
	except(OSError,ValueError,IndexError):pass
	return round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1024,1)
def base_fingerprint(base:str)->str:
	p=Path(base);h=hashlib.sha256();cfg=p/'config.json'
	if cfg.is_file():h.update(cfg.read_bytes())
	h.update('|'.join(f"{w.name}:{w.stat().st_size}"for w in sorted(p.glob('*.safetensors'))).encode());return h.hexdigest()
def sha256_file(p:Path)->str:
	h=hashlib.sha256()
	with p.open('rb')as f:
		for block in iter(lambda:f.read(1<<20),b''):h.update(block)
	return h.hexdigest()
def _encode(rows:list[dict],tok,system:str,max_len:int,pad:int)->list[tuple[list[int],list[int]]]:
	out=[];eos=tok.eos_token_id
	for r in rows:
		if isinstance(r.get('messages'),list):msgs=r['messages'];split=next((i for(i,m)in enumerate(msgs)if m.get('role')=='assistant'),len(msgs));ptxt=tok.apply_chat_template(msgs[:split],tokenize=False,add_generation_prompt=True);ctext=str(msgs[split]['content'])if split<len(msgs)else''
		else:ptxt=tok.apply_chat_template([{'role':'system','content':str(r.get('system')or system)},{'role':'user','content':str(r['prompt'])}],tokenize=False,add_generation_prompt=True);ctext=str(r['completion'])
		p=tok.encode(ptxt,add_special_tokens=False);c=tok.encode(ctext,add_special_tokens=False)+[eos]
		if len(c)>=max_len:c=c[:max_len-1]
		if len(p)+len(c)>max_len:p=p[-(max_len-len(c)):]
		out.append((p+c,[-100]*len(p)+c))
	return out
def _batch(examples:list[tuple[list[int],list[int]]],pad:int):
	n=max(len(ids)for(ids,_)in examples);x=torch.full((len(examples),n),pad,dtype=torch.long);y=torch.full((len(examples),n),-100,dtype=torch.long);m=torch.zeros((len(examples),n),dtype=torch.long)
	for(i,(ids,labs))in enumerate(examples):x[i,:len(ids)]=torch.tensor(ids);y[i,:len(labs)]=torch.tensor(labs);m[i,:len(ids)]=1
	return x,y,m
def _loss(model,x,y,m):inner=model.get_base_model();hidden=inner.model(input_ids=x,attention_mask=m,use_cache=False).last_hidden_state[:,:-1];target=y[:,1:];keep=target!=-100;logits=inner.lm_head(hidden[keep]);return F.cross_entropy(logits.float(),target[keep],ignore_index=-100)
def train_lora(*,base:str,data:str,out:str,epochs:int=2,lr:float=.0001,rank:int=8,batch_size:int=4,max_len:int=192,max_samples:int=0,threads:int=4,seed:int=20261226,val_ratio:float=.08,bf16:bool=True,system:str=DEFAULT_SYSTEM,target_modules:tuple[str,...]=('q_proj','k_proj','v_proj','o_proj','gate_proj','up_proj','down_proj'),export_zip:str='')->dict:
	torch.set_num_threads(max(1,threads));random.seed(seed);torch.manual_seed(seed);started=time.perf_counter();tok=AutoTokenizer.from_pretrained(base,local_files_only=True);pad=tok.pad_token_id if tok.pad_token_id is not None else tok.eos_token_id;model=AutoModelForCausalLM.from_pretrained(base,local_files_only=True,dtype=torch.bfloat16 if bf16 else torch.float32);model.config.use_cache=False;model=get_peft_model(model,LoraConfig(r=rank,lora_alpha=rank*2,lora_dropout=.05,bias='none',task_type='CAUSAL_LM',target_modules=list(target_modules)));rows=[json.loads(line)for line in Path(data).read_text(encoding='utf-8').splitlines()if line.strip()];random.shuffle(rows)
	if max_samples>0:rows=rows[:max_samples]
	if len(rows)<2:raise ValueError('LoRA 训练至少需要 2 条有效样本')
	cut=max(1,min(len(rows)-1,int(len(rows)*val_ratio)));val,train=rows[:cut],rows[cut:];t_tok=time.perf_counter();tx,vx=_encode(train,tok,system,max_len,pad),_encode(val,tok,system,max_len,pad);tokenize_ms=round((time.perf_counter()-t_tok)*1000,1);opt=torch.optim.AdamW((p for p in model.parameters()if p.requires_grad),lr=lr,weight_decay=.01);sched=torch.optim.lr_scheduler.CosineAnnealingLR(opt,T_max=max(1,(len(tx)+batch_size-1)//batch_size*max(1,epochs)),eta_min=lr*.2);curve,val_curve,step_ms=[],[],[];best_val,best_state=float('inf'),None;model.train();t_train=time.perf_counter()
	for _ in range(max(1,epochs)):
		order=list(range(len(tx)));random.shuffle(order)
		for i in range(0,len(order),batch_size):
			b=[tx[j]for j in order[i:i+batch_size]];x,y,m=_batch(b,pad);opt.zero_grad(set_to_none=True);s=time.perf_counter()
			with torch.autocast('cpu',dtype=torch.bfloat16,enabled=bf16):loss=_loss(model,x,y,m)
			loss.backward();torch.nn.utils.clip_grad_norm_((p for p in model.parameters()if p.requires_grad),1.);opt.step();sched.step();step_ms.append((time.perf_counter()-s)*1000);curve.append(round(float(loss.detach()),5))
		model.eval()
		with torch.inference_mode():
			vx_t,vy_t,vm_t=_batch(vx,pad)
			with torch.autocast('cpu',dtype=torch.bfloat16,enabled=bf16):vloss=round(float(_loss(model,vx_t,vy_t,vm_t)),5);val_curve.append(vloss)
		if vloss<best_val:best_val=vloss;best_state={k:v.detach().cpu().clone()for(k,v)in model.state_dict().items()if'lora_'in k}
		model.train()
	train_ms=(time.perf_counter()-t_train)*1000
	if best_state is not None:model.load_state_dict(best_state,strict=False)
	model.config.use_cache=True;out_p=Path(out);out_p.mkdir(parents=True,exist_ok=True);model.save_pretrained(str(out_p),safe_serialization=True);tok.save_pretrained(str(out_p));trainable=sum(p.numel()for p in model.parameters()if p.requires_grad);total=sum(p.numel()for p in model.parameters());data_hash=hashlib.sha256(Path(data).read_bytes()).hexdigest();metrics={'base':os.path.abspath(base),'base_fingerprint':base_fingerprint(base),'dataset_sha256':data_hash,'samples':len(rows),'train':len(train),'val':len(val),'epochs':epochs,'lr':lr,'rank':rank,'batch_size':batch_size,'max_len':max_len,'trainable_params':trainable,'total_params':total,'trainable_pct':round(trainable/total*100,3),'loss_start':curve[0],'loss_end':curve[-1],'loss_min':min(curve),'val_losses':val_curve,'best_val_loss':min(val_curve),'selected_epoch':val_curve.index(min(val_curve))+1,'steps':len(curve),'elapsed_s':round(time.perf_counter()-started,2),'train_ms':round(train_ms,1),'tokenize_ms':tokenize_ms,'step_ms_mean':round(sum(step_ms)/len(step_ms),1),'peak_rss_mb':_rss(),'threads':threads,'bf16':bf16,'backend':'peft-lora-sft','loss_curve':curve};(out_p/'metrics.json').write_text(json.dumps(metrics,ensure_ascii=False,indent=2)+'\n',encoding='utf-8');manifest={'format':'tangram-persona-v1','equation':'agent = model + harness','base_fingerprint':metrics['base_fingerprint'],'base_model':os.path.basename(os.path.abspath(base)),'dataset_sha256':data_hash,'adapter_sha256':sha256_file(out_p/'adapter_model.safetensors'),'metrics_file':'metrics.json','local_only':True};(out_p/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
	if export_zip:
		zp=Path(export_zip);zp.parent.mkdir(parents=True,exist_ok=True);names=[p.name for p in out_p.iterdir()if p.is_file()and p.suffix in('.json','.safetensors','.jinja')]
		with zipfile.ZipFile(zp,'w',compression=zipfile.ZIP_DEFLATED)as z:
			for name in names:z.write(out_p/name,arcname=name)
		manifest['bundle_zip_sha256']=sha256_file(zp);(out_p/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
	return metrics
def main()->None:ap=argparse.ArgumentParser();ap.add_argument('--base',required=True);ap.add_argument('--data',default=str(Path(__file__).parent/'persona_seed.jsonl'));ap.add_argument('--out',default=str(Path(__file__).parent/'adapters'/'persona-lora'));ap.add_argument('--export',default='');ap.add_argument('--epochs',type=int,default=2);ap.add_argument('--lr',type=float,default=.0001);ap.add_argument('--rank',type=int,default=8);ap.add_argument('--batch-size',type=int,default=4);ap.add_argument('--max-len',type=int,default=192);ap.add_argument('--max-samples',type=int,default=0);ap.add_argument('--threads',type=int,default=4);ap.add_argument('--seed',type=int,default=20261226);ap.add_argument('--val-ratio',type=float,default=.08);ap.add_argument('--bf16',action='store_true',default=True);ap.add_argument('--no-bf16',dest='bf16',action='store_false');a=ap.parse_args();m=train_lora(base=a.base,data=a.data,out=a.out,epochs=a.epochs,lr=a.lr,rank=a.rank,batch_size=a.batch_size,max_len=a.max_len,max_samples=a.max_samples,threads=a.threads,seed=a.seed,val_ratio=a.val_ratio,bf16=a.bf16,export_zip=a.export);print(json.dumps({k:v for(k,v)in m.items()if k!='loss_curve'},ensure_ascii=False))
if __name__=='__main__':main()
