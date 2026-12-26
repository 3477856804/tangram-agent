from __future__ import annotations;import ipaddress;import json;import os;import re;import shlex;import shutil;import sys;from pathlib import Path;from urllib.parse import urlsplit;POLICY_PATH=Path(__file__).with_name('sandbox_policy.json');__all__=['POLICY_PATH','SandboxPolicyError','load_policy','validate_command','safe_env']
class SandboxPolicyError(ValueError):pass
_policy_cache:tuple[float,int,dict]|None=None;_SAFE_PATH_CACHE:str|None=None;_WHICH_CACHE:dict[str,str]={}
def _build_roots(policy:dict)->list[str]:
	roots:list[str]=[]
	for raw in policy.get('denied_paths',[])or[]:
		try:p=os.path.realpath(os.path.expanduser(str(raw)))
		except(OSError,ValueError):continue
		roots.append(p.rstrip(os.sep))
	return roots
def load_policy()->dict:
	global _policy_cache;st=POLICY_PATH.stat();cached=_policy_cache
	if cached is not None and cached[0]==st.st_mtime and cached[1]==st.st_size:return cached[2]
	data=json.loads(POLICY_PATH.read_text(encoding='utf-8'))
	if not isinstance(data,dict)or'allow'not in data:raise ValueError('sandbox_policy.json 结构非法')
	data['_deny_res']=[re.compile('(?<!\\w)'+re.escape(str(phrase))+'(?!\\w)')for phrase in data.get('deny')or[]];data['_roots']=_build_roots(data);_policy_cache=st.st_mtime,st.st_size,data;return data
_CONTROL_RE=re.compile('[\\x00-\\x1f\\x7f]')
def _safe_path()->str:
	global _SAFE_PATH_CACHE
	if _SAFE_PATH_CACHE is not None:return _SAFE_PATH_CACHE
	parts=['/usr/local/sbin','/usr/local/bin','/usr/sbin','/usr/bin','/sbin','/bin'];interpreter_dir=os.path.dirname(os.path.abspath(sys.executable))
	if interpreter_dir and interpreter_dir not in parts:parts.insert(0,interpreter_dir)
	_SAFE_PATH_CACHE=os.pathsep.join(parts);return _SAFE_PATH_CACHE
_SAFE_ENV_KEYS='LANG','LC_ALL','LC_CTYPE','TZ'
def safe_env(workspace:str|Path)->dict[str,str]:ws=str(Path(workspace).resolve());env={k:os.environ[k]for k in _SAFE_ENV_KEYS if k in os.environ};env.update({'PATH':_safe_path(),'HOME':ws,'TMPDIR':ws,'TERM':'dumb','SHELL':'/bin/sh'});return env
def _roots(policy:dict)->list[str]:
	roots=policy.get('_roots')
	if roots is None:roots=_build_roots(policy);policy['_roots']=roots
	return roots
def _check_url(token:str)->None:
	try:parts=urlsplit(token);host=(parts.hostname or'').strip('[]').lower()
	except ValueError as exc:raise SandboxPolicyError(f"非法 URL 参数：{token[:80]}")from exc
	if not host:raise SandboxPolicyError('URL 参数缺少主机名')
	if host in('localhost','metadata','metadata.google.internal','169.254.169.254','100.100.100.200')or host.endswith(('.localhost','.internal','.local')):raise SandboxPolicyError(f"URL 参数指向内部地址，已拒绝：{host}")
	try:addr=ipaddress.ip_address(host)
	except ValueError:return
	if addr.is_private or addr.is_loopback or addr.is_link_local or addr.is_reserved or addr.is_multicast or addr.is_unspecified:raise SandboxPolicyError(f"URL 参数指向非公网地址，已拒绝：{host}")
def _check_path_value(value:str,workspace:Path,denied_roots:list[str],original:str)->None:
	expanded=os.path.expanduser(value)
	if os.path.isabs(expanded):resolved=os.path.realpath(expanded)
	else:resolved=os.path.realpath(os.path.join(str(workspace),expanded))
	ws=str(workspace)
	for root in denied_roots:
		if resolved==root or resolved.startswith(root+os.sep):raise SandboxPolicyError(f"命令引用了被禁止的敏感路径：{original[:80]}")
	if not(resolved==ws or resolved.startswith(ws+os.sep)):raise SandboxPolicyError(f"命令路径越出沙箱工作区（只允许工作区内的相对/绝对路径）：{original[:80]}")
def _check_arg(arg:str,workspace:Path,denied_roots:list[str])->None:
	if not arg or arg=='-':return
	if arg.startswith(('http://','https://','ftp://','file://')):
		if arg.startswith('file://'):raise SandboxPolicyError('禁止 file:// 协议参数')
		_check_url(arg);return
	if arg.startswith('--')and'='in arg:_check_path_value(arg.split('=',1)[1],workspace,denied_roots,arg);return
	if arg.startswith('-'):return
	looks_like_path=arg.startswith(('/','~','./','../'))or'/'in arg or arg in('.','..')
	if not looks_like_path:return
	_check_path_value(arg,workspace,denied_roots,arg)
def validate_command(command:str,workspace:str|Path,policy:dict|None=None)->tuple[list[str],dict]:
	if not isinstance(command,str)or not command.strip():raise SandboxPolicyError('command 为空')
	if _CONTROL_RE.search(command):raise SandboxPolicyError('命令包含控制字符/换行，拒绝执行')
	pol=policy if policy is not None else load_policy();allow={str(x)for x in pol.get('allow')or[]}
	if not allow:raise SandboxPolicyError('沙箱策略未定义 allow 白名单，拒绝执行（fail-closed）')
	try:argv=shlex.split(command,posix=True)
	except ValueError as exc:raise SandboxPolicyError(f"命令无法安全解析（引号不闭合等）：{exc}")from exc
	if not argv:raise SandboxPolicyError('命令解析后为空')
	prog=argv[0]
	if os.path.basename(prog)!=prog or prog not in allow:raise SandboxPolicyError(f"命令 {prog[:60]!r} 不在沙箱白名单内")
	normalized=' '.join(argv);deny_res=pol.get('_deny_res')
	if deny_res is None:deny_res=[re.compile('(?<!\\w)'+re.escape(str(phrase))+'(?!\\w)')for phrase in pol.get('deny')or[]];pol['_deny_res']=deny_res
	for res in deny_res:
		if res.search(normalized):raise SandboxPolicyError(f"命令命中沙箱拒绝列表：{res.pattern}")
	resolved_prog=_WHICH_CACHE.get(prog)
	if resolved_prog is None:
		resolved_prog=shutil.which(prog,path=_safe_path())
		if resolved_prog:_WHICH_CACHE[prog]=resolved_prog
	if not resolved_prog:raise SandboxPolicyError(f"白名单程序 {prog!r} 在受控 PATH 中不存在")
	ws=Path(workspace).resolve();roots=_roots(pol)
	for arg in argv[1:]:_check_arg(arg,ws,roots)
	return[resolved_prog]+argv[1:],pol
