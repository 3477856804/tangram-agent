from __future__ import annotations;import os;import threading;from dataclasses import dataclass,field;from typing import List;__all__=['GenerationPlan','DeepInferPlanner','estimate_tokens','prefill_chunks','stable_prompt']
def estimate_tokens(text:str)->int:
	if not text:return 0
	cjk=0;words=0;symbols=0;in_word=False
	for ch in text:
		o=ord(ch)
		if 13312<=o<=19903 or 19968<=o<=40959 or 12352<=o<=12543:cjk+=1;in_word=False
		elif 65<=o<=90 or 97<=o<=122:
			if not in_word:words+=1
			in_word=True
		elif ch.isspace():in_word=False
		else:symbols+=1;in_word=False
	total=cjk+int(words*1.3+.999)+symbols
	if cjk and words:total+=1
	return total
def prefill_chunks(prompt_tokens:int)->List[int]:
	if prompt_tokens<=0:return[]
	out:List[int]=[];left=prompt_tokens;size=128
	while left>0:take=min(left,size);out.append(take);left-=take;size=min(1024,size*2)
	return out
def stable_prompt(system:str,prompt:str)->str:
	s=(system or'').strip();p=(prompt or'').strip()
	if not s:return p
	if not p:return s
	return f"{s}\n\n{p}"
@dataclass
class GenerationPlan:prompt:str;max_tokens:int;prompt_tokens:int;prefill_chunks:List[int];draft_tokens:int;prefix_reused:bool;threads:int
@dataclass
class DeepInferPlanner:
	context_size:int=2048;threads:int=0;max_draft_tokens:int=6;_last_prefix:str='';_prefix_hits:int=0;_prefix_misses:int=0;_drafted:int=0;_accepted:int=0;_rounds:int=0;_acceptance_ema:float=.0;_generations:int=0;_prompt_tokens:int=0;_completion_tokens:int=0;_latency_ms:float=.0;_lock:threading.Lock=field(default_factory=threading.Lock)
	def __post_init__(self)->None:
		if self.threads<=0:self.threads=self.default_threads(self.context_size)
		if self.max_draft_tokens<0:self.max_draft_tokens=0
	@staticmethod
	def default_threads(context_size:int=2048)->int:
		try:cores=len(os.sched_getaffinity(0))
		except(AttributeError,OSError):cores=os.cpu_count()or 1
		n=max(1,min(4,cores))
		if context_size<=1024:n=max(1,min(n,2))
		try:budget=int(os.environ.get('OMP_NUM_THREADS',''))
		except ValueError:budget=0
		if budget>0:n=min(n,budget)
		return n
	def _observe_prefix(self,system:str)->bool:
		key=(system or'').strip();hit=bool(key)and key==self._last_prefix
		if hit:self._prefix_hits+=1
		else:self._prefix_misses+=1
		self._last_prefix=key;return hit
	def draft_length(self)->int:
		if self._rounds<2:return min(2,self.max_draft_tokens)
		if self._acceptance_ema>=.75:return min(self.max_draft_tokens,6)
		if self._acceptance_ema>=.5:return min(self.max_draft_tokens,4)
		if self._acceptance_ema>=.3:return min(self.max_draft_tokens,2)
		return 0
	def plan(self,system:str,prompt:str,max_tokens:int)->GenerationPlan:full=stable_prompt(system,prompt);prompt_tokens=estimate_tokens(full)+16;budget=max(16,self.context_size-prompt_tokens-64);reused=self._observe_prefix(system);return GenerationPlan(prompt=full,max_tokens=max(1,min(int(max_tokens),budget)),prompt_tokens=prompt_tokens,prefill_chunks=prefill_chunks(prompt_tokens),draft_tokens=self.draft_length(),prefix_reused=reused,threads=self.threads)
	def record(self,*,prompt_tokens:int,completion_tokens:int,latency_ms:float,drafted:int=0,accepted:int=0)->None:
		with self._lock:
			self._generations+=1;self._prompt_tokens+=int(prompt_tokens);self._completion_tokens+=int(completion_tokens);self._latency_ms+=float(latency_ms)
			if drafted>0:self._rounds+=1;acc=max(0,min(int(accepted),int(drafted)));self._drafted+=int(drafted);self._accepted+=acc;ratio=acc/drafted;self._acceptance_ema=ratio if self._rounds==1 else self._acceptance_ema*.7+ratio*.3
	def metrics(self)->dict:total_prefix=self._prefix_hits+self._prefix_misses;return{'generations':self._generations,'prompt_tokens':self._prompt_tokens,'completion_tokens':self._completion_tokens,'avg_latency_ms':round(self._latency_ms/self._generations,1)if self._generations else .0,'tokens_per_second':round(self._completion_tokens*1000/self._latency_ms,2)if self._latency_ms else .0,'prefix':{'hits':self._prefix_hits,'misses':self._prefix_misses,'hit_rate':round(self._prefix_hits/total_prefix,3)if total_prefix else .0},'speculation':{'rounds':self._rounds,'drafted':self._drafted,'accepted':self._accepted,'acceptance_ema':round(self._acceptance_ema,3)},'threads':self.threads,'context_size':self.context_size}
