from __future__ import annotations;import ast;import ipaddress;import operator;import os;import re;import socket;import sys;import tempfile;import threading;import time;import urllib.error;import urllib.request;from pathlib import Path;from typing import Callable,Optional;from urllib.parse import urlsplit;from.memory import MemoryStore;CAPABILITIES_TEXT='我是檀阁瑞木 Tangram，你的本地专属 AI Agent。现在就能替你办事：\n1) 精确计算：直接发算式（支持中文数字与加减乘除）\n2) 定时提醒：说「三分钟后提醒我喝水」，到点我主动发消息给你\n3) 时间日期：随时问我现在几点、今天几号\n4) 天气查询：「北京天气怎么样」（Open-Meteo 实时接口）\n5) 开放域问答：配置本地 GGUF 权重或云端 API 后由真实模型回答；没配置就如实告诉你，绝不编造\n6) 记忆：聊天内容与长期笔记真实落盘在本机，下次还能问我要';_CN_NUM={'零':0,'一':1,'二':2,'三':3,'四':4,'五':5,'六':6,'七':7,'八':8,'九':9,'十':10,'两':2,'半':.5}
def _cn_to_num(s:str)->Optional[float]:
	if not s:return None
	if s in _CN_NUM:v=_CN_NUM[s];return float(v)
	if s=='百'or s.startswith('百'):return None
	total,cur=.0,.0
	if'百'in s:head,s=s.split('百',1);total+=(_CN_NUM.get(head,1)if head else 1)*100
	if'十'in s:
		head,tail=s.split('十',1);cur+=(_CN_NUM.get(head,1)if head else 1)*10
		if tail:cur+=_CN_NUM.get(tail,0)
		total+=cur
	elif s:total+=_CN_NUM.get(s,0)
	return total if total>0 else None
def _normalize_math(text:str)->str:
	reps={'除以':'/','乘以':'*','加':'+','减':'-','乘':'*','除':'/','乘方':'**','的平方':'**2','减号':'-'}
	for(k,v)in reps.items():text=text.replace(k,v)
	def sub_cn(m):val=_cn_to_num(m.group(0));return str(int(val))if val is not None and float(val).is_integer()else str(val)if val else m.group(0)
	text=re.sub('[零一二三四五六七八九十两百]{1,6}',sub_cn,text);return text
_ALLOWED_OPS={ast.Add:operator.add,ast.Sub:operator.sub,ast.Mult:operator.mul,ast.Div:operator.truediv,ast.FloorDiv:operator.floordiv,ast.Mod:operator.mod,ast.Pow:operator.pow,ast.USub:operator.neg,ast.UAdd:operator.pos};_MAX_POW_EXPONENT=10000;_MAX_POW_BASE=10**12
def math_eval(expr:str):
	node=ast.parse(expr,mode='eval').body
	def _ev(n):
		if isinstance(n,ast.Constant)and isinstance(n.value,(int,float)):return n.value
		if isinstance(n,ast.BinOp)and type(n.op)in _ALLOWED_OPS:
			left,right=_ev(n.left),_ev(n.right)
			if isinstance(n.op,ast.Pow):
				if isinstance(right,(int,float))and abs(right)>_MAX_POW_EXPONENT:raise ValueError('exponent out of safe range')
				if isinstance(left,(int,float))and abs(left)>_MAX_POW_BASE:raise ValueError('base out of safe range')
			return _ALLOWED_OPS[type(n.op)](left,right)
		if isinstance(n,ast.UnaryOp)and type(n.op)in _ALLOWED_OPS:return _ALLOWED_OPS[type(n.op)](_ev(n.operand))
		raise ValueError('forbidden node')
	return _ev(node)
def try_math(text:str)->Optional[str]:
	m=re.search('计算[:：]?\\s*(.+)',text);expr_src=m.group(1)if m else text;expr=_normalize_math(expr_src);expr=re.sub('[^\\d+\\-*/%.()]+',' ',expr).strip()
	if not expr or not re.search('\\d\\s*[-+*/%].*\\d',expr):return None
	try:val=math_eval(expr)
	except Exception:return None
	if isinstance(val,float)and val.is_integer():val=int(val)
	shown=_normalize_math(expr_src);shown=re.sub('\\s+',' ',shown);return f"算过了：{shown} = {val}（真实计算，不是模型猜的）"
def try_identity(text:str)->Optional[str]:
	if re.search('你是谁|你叫(什么)?|自我介绍|你是什么',text):return'我是檀阁瑞木 Tangram——住在你设备里的个人专属 AI Agent，本地推理、接入微信/QQ、能记事和设提醒。不是七巧板，是干活的那个。'
	if re.search('什么模型|用的啥模型|模型是',text):
		local=os.environ.get('TANGRAM_MODEL','');cloud=all(os.environ.get(k)for k in('TANGRAM_API_BASE','TANGRAM_API_KEY','TANGRAM_API_MODEL'))
		if cloud:src='已配置的 OpenAI 兼容云端 API（TANGRAM_API_MODEL）'
		elif local:src=f"本地权重 {os.path.basename(local)}（真实 GGUF/HF 推理）"
		else:src='当前未配置任何模型：算术/报时/提醒/天气/检索由确定性能力真实执行，开放域问答需配置本地 GGUF 或云端 API，不会编造答案'
		return f"我的身份是 Tangram；当前推理来源是：{src}。模型只是我的一部分。"
	if re.search('(你|您)(可以|能|会不会|会|能)\\s*(干|做|搞|帮忙做)[a-zA-Z吗啥什么]*|有(哪些)?功能|能帮我|你会什么|都能干什么',text)or re.search('你可以干什么|你能做什么|你会干什么|你能干啥',text):return CAPABILITIES_TEXT
	return None
def try_time(text:str)->Optional[str]:
	from datetime import datetime,timezone;now=datetime.now().astimezone();tz=now.tzinfo;tzname=tz.tzname(now)if tz is not None else'本地时区';offset=now.utcoffset();off_txt=''
	if offset is not None:total=int(offset.total_seconds()//60);off_txt=f"UTC{'+'if total>=0 else'-'}{abs(total)//60:02d}:{abs(total)%60:02d}"
	zone=f"{tzname} {off_txt}".strip()or'设备本地时区';utc=datetime.now(timezone.utc).strftime('%H:%M:%S')
	if re.search('几点|现在.{0,3}时间|报时',text):return f"现在是 {now.strftime('%H:%M:%S')}（设备本地时间，{zone}）；UTC {utc}。"
	if re.search('今天几号|今天(是)?(星期|周)几|几月几号|日期',text):weekday='星期'+'一二三四五六日'[now.weekday()];return f"今天是 {now.strftime('%Y-%m-%d')} {weekday}（设备本地日历，{zone}）。"
	return None
_RE_RECUR=re.compile('每天\\s*(?:早上|上午|中午|下午|晚上)?\\s*(\\d{1,2})\\s*(?:点|时)(?:\\s*(半|(\\d{1,2})\\s*分))?\\s*(?:给我发|给我报|发|播报|提醒我|告诉我|推送|发我)\\s*(.+)')
def _next_daily_seconds(hour:int,minute:int)->tuple[float,float]:
	now=time.localtime();today_target=time.mktime((now.tm_year,now.tm_mon,now.tm_mday,hour,minute,0,0,0,-1));due=today_target
	if due<=time.time():due+=86400
	return due-time.time(),864e2
def parse_recurring(text:str)->Optional[tuple[float,float,str,str]]:
	m=_RE_RECUR.search(text or'')
	if not m:return None
	hour=int(m.group(1))%24;minute=30 if m.group(2)else int(m.group(3)or 0);task=(m.group(4)or'').strip().rstrip('。！!.')
	if not task:return None
	delay,recur=_next_daily_seconds(hour,minute);return delay,recur,f"每天 {hour:02d}:{minute:02d}「{task}」",task
_LAST_CODE:dict[str,str]={}
def remember_code(text:str)->None:
	import re as _re;m=list(_re.finditer('```(?:python|py)\\n(.*?)```',text or'',_re.S))
	if m:_LAST_CODE['py']=m[-1].group(1)
def try_exec(text:str)->Optional[str]:
	import re as _re;m=_re.search('```(?:python|py)\\n(.*?)```',text or'',_re.S);code=m.group(1)if m else _LAST_CODE.get('py')or'';trigger=bool(_re.search('运行|执行|跑一下|跑起来|实测|试试|帮我跑|做成可运行|验证一下',text or''))
	if not trigger or not code.strip():return None
	if os.environ.get('TANGRAM_ALLOW_CODE_EXEC','')!='1':return'代码实测能力默认关闭：聊天消息里的代码不可信。如需启用，请由设备所有者显式设置 TANGRAM_ALLOW_CODE_EXEC=1，启用后在独立资源限额子进程中执行，且不继承宿主环境变量。'
	import subprocess;work=Path(os.environ.get('TANGRAM_DATA',tempfile.gettempdir()))/'code_sandbox';work.mkdir(parents=True,exist_ok=True)
	def _limits():import resource;resource.setrlimit(resource.RLIMIT_AS,(512*1024*1024,512*1024*1024));resource.setrlimit(resource.RLIMIT_CPU,(5,5));resource.setrlimit(resource.RLIMIT_FSIZE,(1024*1024,1024*1024))
	env={'PATH':os.defpath,'HOME':str(work),'TMPDIR':str(work),'LANG':'C.UTF-8'}
	try:proc=subprocess.run([sys.executable,'-I','-B','-c',code],cwd=str(work),env=env,capture_output=True,text=True,timeout=10,preexec_fn=_limits if os.name=='posix'else None)
	except subprocess.TimeoutExpired:return'代码沙箱执行超时（10s），进程已终止。'
	except OSError as exc:return f"代码沙箱启动失败：{exc}"
	out,err=proc.stdout[:1500],proc.stderr[:800];return f"沙箱实测退出码 {proc.returncode}：\n{out or'(无输出)'}"+(f"\n错误：{err}"if err else'')
def try_recurring(text:str,key:str,register:Callable)->Optional[str]:
	parsed=parse_recurring(text)
	if not parsed:return None
	delay,recur,show,task=parsed;register(delay,show,key,recur,task);hh=int(delay//3600);when=time.strftime('%m-%d %H:%M',time.localtime(time.time()+delay));return f"周期任务已设好：{show}。首次将在 {when}（{hh} 小时后）执行，之后每天同一时间自动推给你。"
_RE_REMIND=re.compile('(?:(\\d+|半|[零一二三四五六七八九十两]+)\\s*(个)?(分钟|小时|秒|天)(?:之?后|以后|后)|(\\d+)\\s*(?:min|分钟))(?:，|,|\\s)*(?:提醒我|叫我|提醒|notify me)[:：]?\\s*(.+)')
def parse_reminder(text:str)->Optional[tuple[float,str]]:
	m=_RE_REMIND.search(text)
	if not m:return None
	num,unit,alt_min,item=m.group(1),m.group(3),m.group(4),m.group(5);item=(item or'').strip().rstrip('。！!.')or'该做的事'
	if alt_min:return int(alt_min)*60,item
	val=_cn_to_num(num)if num else None
	if val is None:return None
	factor={'秒':1,'分钟':60,'小时':3600,'天':86400}.get(unit,60);return val*factor,item
def try_remind(text:str,key:str,register:Callable[[float,str,str],None])->Optional[str]:
	parsed=parse_reminder(text)
	if not parsed:return None
	delay,item=parsed;register(delay,item,key)
	if delay>=3600:human=f"{int(delay//3600)} 小时"
	elif delay>=60:human=f"{int(delay//60)} 分钟"
	else:human=f"{int(delay)} 秒"
	when=time.strftime('%H:%M',time.localtime(time.time()+delay));return f"好，{human}后（{when}）我会主动发消息提醒你：「{item}」。到时候见。"
def synth_speech(text:str,out_path:str)->bool:
	import shutil;import subprocess;binary=shutil.which('espeak-ng')or shutil.which('espeak')
	if not binary:return False
	try:proc=subprocess.run([binary,'-v','cmn','-s','150','-w',out_path,text[:300]],capture_output=True,timeout=20);return proc.returncode==0 and out_path and Path(out_path).stat().st_size>44
	except Exception:return False
def is_safe_url(url:str)->bool:
	import ipaddress;from urllib.parse import urlsplit
	try:
		parts=urlsplit(str(url or'').strip())
		if parts.scheme not in('http','https')or not parts.hostname:return False
		host=parts.hostname.strip('[]').lower()
		if host in('localhost','localhost.localdomain')or host.endswith(('.localhost','.internal','.local'))or'%'in host:return False
		try:addr=ipaddress.ip_address(host)
		except ValueError:return True
		return not(addr.is_private or addr.is_loopback or addr.is_link_local or addr.is_reserved or addr.is_multicast or addr.is_unspecified)
	except Exception:return False
_SSRF_MAX_REDIRECTS=3;_MAX_MEDIA_BYTES=20*1024*1024
def _public_resolved(host:str)->bool:
	try:infos=socket.getaddrinfo(host,None,socket.AF_UNSPEC,socket.SOCK_STREAM)
	except OSError:return False
	addrs=[]
	for info in infos:
		raw=str(info[4][0]).split('%',1)[0]
		try:addrs.append(ipaddress.ip_address(raw))
		except ValueError:continue
	if not addrs:return False
	return all(not(a.is_private or a.is_loopback or a.is_link_local or a.is_reserved or a.is_multicast or a.is_unspecified)for a in addrs)
class _SafeRedirectHandler(urllib.request.HTTPRedirectHandler):
	def redirect_request(self,req,fp,code,msg,headers,newurl):
		if not is_safe_url(newurl):raise urllib.error.URLError('redirect 目标协议/主机被拒绝')
		host=urlsplit(newurl).hostname
		if not host or not _public_resolved(host):raise urllib.error.URLError('redirect 目标解析到内网地址，已拒绝')
		hops=getattr(req,'_tga_redirects',0)
		if hops>=_SSRF_MAX_REDIRECTS:raise urllib.error.URLError('redirect 次数超过上限')
		new=super().redirect_request(req,fp,code,msg,headers,newurl)
		if new is not None:new._tga_redirects=hops+1
		return new
def safe_urlopen(url:str,timeout:float=15.,**kwargs):
	if not is_safe_url(url):raise ValueError('不安全的 URL（协议或主机被拒绝）')
	host=urlsplit(url).hostname
	if host and not _public_resolved(host):raise ValueError('URL 解析到内网/回环/保留地址，已拒绝')
	opener=urllib.request.build_opener(_SafeRedirectHandler());req=urllib.request.Request(url,headers={'User-Agent':'Mozilla/5.0'});return opener.open(req,timeout=timeout,**kwargs)
def _default_media_download(url:str,dest:str)->bool:
	if not is_safe_url(url):return False
	try:
		with safe_urlopen(url,timeout=30)as r:data=r.read(_MAX_MEDIA_BYTES+1)
		if not data or len(data)>_MAX_MEDIA_BYTES:return False
		Path(dest).write_bytes(data);return Path(dest).stat().st_size>100
	except Exception:return False
def _default_media_describe(images:list,question:str):
	import subprocess;args=[sys.executable,str(_ROOT_DIR/'scripts'/'vision_cli.py')]
	for im in images:args+=['--image',im]
	args+=['--question',question]
	try:
		proc=subprocess.run(args,capture_output=True,text=True,timeout=300);out=(proc.stdout or'').strip()
		if proc.returncode==0 and out and not out.startswith('ERROR:'):return out
		return None
	except Exception:return None
_ROOT_DIR=Path(__file__).resolve().parent.parent
def describe_media(items:list,question:str='请用简体中文描述这张图片的内容与关键信息。',download=None,describe=None,cache_dir:str='')->str:
	import hashlib;download=download or _default_media_download;describe=describe or _default_media_describe;cache=Path(cache_dir)if cache_dir else Path(os.environ.get('TANGRAM_DATA',str(Path.home()/'.tangram')))/'media';cache.mkdir(parents=True,exist_ok=True);local:list[str]=[]
	for(i,it)in enumerate(items or[]):
		if not isinstance(it,dict):continue
		url=str(it.get('url')or it.get('file_url')or it.get('file')or'')
		if not url:continue
		if url.startswith('/')and Path(url).is_file():local.append(url);continue
		ext='.jpg'if str(it.get('kind','image'))=='image'else'.mp4';dest=str(cache/(hashlib.md5(url.encode(),usedforsecurity=False).hexdigest()[:16]+ext))
		if not Path(dest).is_file():
			if not download(url,dest):return'你发的这个媒体文件我拿不到（下载失败或需要额外鉴权），这次没法识图——不是我不想看，是真下载不下来。'
		local.append(dest)
	if not local:return'没有收到可识别的图片/视频文件。'
	videos=[x for x in local if x.endswith('.mp4')or x.endswith('.mov')];frames:list[str]=[]
	if videos:
		import subprocess
		with tempfile.TemporaryDirectory():
			r=subprocess.run([sys.executable,str(_ROOT_DIR/'scripts'/'vision_cli.py'),'--video',videos[0],'--question',question,'--frames-only'],capture_output=True,text=True,timeout=120);frames=[x for x in(r.stdout or'').splitlines()if x.endswith('.png')]
			if frames:desc=_default_media_describe(frames,'这是同一视频按时间顺序抽取的关键帧。'+question);return desc or'视频帧拿到了，但视觉模型这次没跑成（内存或依赖），不伪造内容。'
		ans=describe(local,question)
	else:ans=describe(local,question)
	if not ans:return'视觉模型这次没跑成（可能是内存不足或依赖缺失），不伪造识别结果。'
	return ans
def try_weather(text:str)->Optional[str]:
	m=re.search('(?:查|看|看看|报告)?\\s*([\\u4e00-\\u9fa5A-Za-z]{1,12}?)(?:市)?的?天气',text)
	if not m or not m.group(1):return None
	city=m.group(1);city=re.sub('^(今天|明天|后天|现在|最近|这|那)+','',city);city=re.sub('(今天|明天|后天|现在|最近)+$','',city);city=re.sub('(怎么样|如何|多少度|会下雨吗|呢|啊)$','',city)
	if not city or city in('天气','什么'):city=os.environ.get('TANGRAM_HOME_CITY','西安')
	import json as _json;import urllib.parse;import urllib.request
	def _get(url,timeout=12):
		with urllib.request.urlopen(url,timeout=timeout)as r:return _json.loads(r.read().decode())
	try:
		geo=_get(f"https://geocoding-api.open-meteo.com/v1/search?name={urllib.parse.quote(city)}&count=1&language=zh");res=geo.get('results')or[]
		if not res:return f"没找到城市「{city}」，给我个标准城市名试试。"
		lat,lon,name=res[0]['latitude'],res[0]['longitude'],res[0]['name'];w=_get(f"https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}&current=temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m&timezone=Asia%2FShanghai");cur=w.get('current',{});code_map={0:'晴',1:'基本晴',2:'局部多云',3:'阴',45:'雾',48:'雾凇',51:'毛毛雨',53:'小雨',55:'大雨',61:'小雨',63:'中雨',65:'大雨',71:'小雪',73:'中雪',75:'大雪',80:'阵雨',95:'雷雨'};desc=code_map.get(int(cur.get('weather_code',-1)),f"天气代码{cur.get('weather_code')}");return f"{name}现在：{desc}，{cur.get('temperature_2m')}℃，湿度 {cur.get('relative_humidity_2m')}%，风速 {cur.get('wind_speed_10m')} km/h（Open-Meteo 实时，北京时间 {time.strftime('%H:%M')}）。"
	except Exception:return f"暂时连不上天气接口（网络受限或超时），{city}的天气这次没查成——不是我不报，是真查不到。"
def _default_fetch(url:str)->str:
	import urllib.request;req=urllib.request.Request(url,headers={'User-Agent':'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/120 Safari/537.36'})
	with urllib.request.urlopen(req,timeout=12)as r:return r.read().decode('utf-8','replace')
_BING_ALGO=re.compile('<h2><a[^>]*href="([^"]+)"[^>]*>(.*?)</a></h2>\\s*(?:<div[^>]*>)?\\s*<p[^>]*>(.*?)</p>',re.S)
def search_web(query:str,fetcher:Optional[Callable[[str],str]]=None,topk:int=3)->Optional[str]:
	import html as _html;import urllib.parse;q=(query or'').strip()
	if not q:return None
	fetch=fetcher or _default_fetch;url=f"https://cn.bing.com/search?q={urllib.parse.quote(q)}&setlang=zh-hans"
	try:page=fetch(url)
	except Exception:return f"联网搜索暂时连不上（{q} 这次查不到）——可以问我确定性能力：计算/时间/提醒/天气。"
	results=[]
	for _m in _BING_ALGO.finditer(page):
		href,title,snippet=_m.groups();clean=lambda x:_html.unescape(re.sub('<[^>]+>','',x)).strip();t,c=clean(title),clean(snippet);href_clean=href.split('url=')[-1]if'url='in href else href
		if not t or not c or href_clean.startswith('/')or'bing.com'in href_clean:continue
		results.append(f"{len(results)+1}. {t}\n   {c[:110]}\n   来源：{href_clean[:90]}")
		if len(results)>=topk:break
	if not results:return f"搜了但页面结构变了，这次没提出「{q}」的结果——不编造，稍后再试或换个关键词。"
	return'「'+q+'」联网结果（Bing 实时）：\n'+'\n'.join(results)
def try_search(text:str)->Optional[str]:
	m=re.search('(?:搜索|搜一下|网上查|联网查|帮我查一下|查一下)[:：]?\\s*(.+)',text)
	if not m:return None
	q=re.sub('(是什么|干嘛的|是谁|的资料|信息)$','',m.group(1)).strip();return search_web(q)if q else None
_RE_REMEMBER=re.compile('^(?:请)?(?:记住|记下|帮我记住|帮我记下)[:：]?\\s*(.+)$',re.S);_RE_FORGET=re.compile('^(?:请)?(?:忘记|忘掉|删掉记忆|删除记忆)[:：]?\\s*(.+)$',re.S)
def try_remember(text:str,memory:MemoryStore)->Optional[str]:
	m=_RE_REMEMBER.match((text or'').strip())
	if not m:return None
	content=(m.group(1)or'').strip().rstrip('。！!.')
	if not content or content.endswith(('吗','么','?','？')):return None
	res=memory.save_fact(content,source='user-explicit')
	if res['ok']:fact=res['fact'];shown=content[:60];return f"记住了：{shown}（id={fact.id}，已进长期记忆，可随时让我忘记）"
	if res['reason']=='secret-rejected':return'这条内容里有密钥/令牌类信息，我不能记进记忆（已拒绝保存）。'
	if res['reason']=='remember-off':return'长期记忆开关是关着的，这次没记。先打开 remember 开关再让我记。'
	if res['reason']=='too-long':return'这条太长了（超过 2000 字），没记进去，拆短一点再让我记。'
	return'这次没记进去，换个说法再试试。'
def try_forget(text:str,memory:MemoryStore)->Optional[str]:
	m=_RE_FORGET.match((text or'').strip())
	if not m:return None
	query=(m.group(1)or'').strip().rstrip('。！!.')
	if not query:return None
	res=memory.forget_fact(query)
	if res['deleted']:return f"已忘记 {res['deleted']} 条相关记忆，删后不可恢复。"
	return f"没找到和「{query[:40]}」相关的长期记忆，没删任何东西。"
class Brain:
	def __init__(self,deliver:Optional[Callable[[str,str],None]]=None,llm:Optional[Callable[[str],str]]=None,memory:Optional[MemoryStore]=None,audit=None)->None:self.deliver=deliver or(lambda key,text:None);self.llm=llm;self._memory=memory;self._audit=audit;(self._reminders):list[list]=[];self._lock=threading.Lock();(self._timer):Optional[threading.Thread]=None;self._stop=threading.Event()
	@property
	def memory(self)->MemoryStore:
		if self._memory is None:self._memory=MemoryStore(audit=self._audit)
		return self._memory
	def remember_fact(self,text:str,**kwargs)->dict:return self.memory.save_fact(text,**kwargs)
	def forget_fact(self,query:str)->dict:return self.memory.forget_fact(query)
	def recall_facts(self,query:str='',**kwargs)->list:
		if(query or'').strip():return self.memory.search_facts(query)
		return self.memory.list_facts(**kwargs)
	def session_summary(self,key:str='')->list:return self.memory.session_summary(key or'default')
	def _learn_turn(self,key:str,role:str,text:str)->None:
		try:self.memory.learn_turn(key,role,text)
		except Exception:pass
	def _register(self,delay:float,item:str,key:str,recur:float=0,task:Optional[str]=None)->None:
		with self._lock:self._reminders.append([time.time()+delay,item,key,recur,task])
		self._ensure_timer()
	def _ensure_timer(self)->None:
		if self._timer is not None and self._timer.is_alive():return
		self._timer=threading.Thread(target=self._run_timer,daemon=True,name='tangram-remind');self._timer.start()
	def _run_timer(self)->None:
		while not self._stop.wait(2.):self._fire_due()
	def _fire_due(self,at:Optional[float]=None)->int:
		now=at if at is not None else time.time();due=[]
		with self._lock:
			keep=[]
			for e in self._reminders:(due if e[0]<=now else keep).append(e)
			self._reminders=keep
		for(when,item,key,recur,task)in due:
			try:
				if task:out=self.handle(task,key);self.deliver(key,f"[周期任务] {out or item}")
				else:self.deliver(key,f"[提醒] {item}")
			except Exception:pass
			if recur>0:
				with self._lock:self._reminders.append([time.time()+recur,item,key,recur,task])
				self._ensure_timer()
		return len(due)
	def handle(self,text:str,key:str='',learn:bool=True)->Optional[str]:
		t=(text or'').strip()
		if not t:return None
		if learn:self._learn_turn(key or'default','user',t)
		out=try_identity(t)
		if not out:out=try_time(t)
		if not out:out=try_math(t)
		if not out:out=try_exec(t)
		if not out:out=try_recurring(t,key or'default',self._register)
		if not out:out=try_remind(t,key or'default',self._register)
		if not out and'天气'in t:out=try_weather(t)
		if not out:out=try_search(t)
		if not out:out=try_remember(t,self.memory)
		if not out:out=try_forget(t,self.memory)
		if not out and self.llm is not None:
			try:out=self.llm(t)
			except Exception:out='本地模型刚才没答上来（推理异常），换个问法试试。'
			if out and learn:self._learn_turn(key or'default','assistant',out)
			return out
		if out and learn:self._learn_turn(key or'default','assistant',out)
		return out or None
	def shutdown(self)->None:self._stop.set()
_default=Brain()
def respond(text:str,key:str='')->Optional[str]:return _default.handle(text,key)
