from __future__ import annotations;import concurrent.futures;import hashlib;import json;import os;import re;import shutil;import sys;import time;import urllib.request;from pathlib import Path
def sha256_file(path:Path)->str:
	h=hashlib.sha256()
	with path.open('rb')as f:
		for chunk in iter(lambda:f.read(4*1024*1024),b''):h.update(chunk)
	return h.hexdigest()
def target_platform_from(args:list[str])->str:
	for(i,a)in enumerate(args):
		if a=='--target-platform'and i+1<len(args):return args[i+1]
		if a.startswith('--target-platform='):return a.split('=',1)[1]
	joined=' '.join(args)
	if'android-x64'in joined:return'android-x64'
	if'android-arm64'in joined:return'android-arm64'
	return''
def select_keys(platform:str,args:list[str])->list[str]:
	ov=os.environ.get('TGA_SANDBOX_ARCH','').strip().lower()
	if ov in('none','off','false','0'):return[]
	if ov in('arm64','android-arm64'):return['ubuntu-arm64']
	if ov in('x64','x86_64','linux-x64','android-x64'):return['ubuntu-x64']
	if ov=='all':return['ubuntu-arm64','ubuntu-x64']
	if platform=='android':tp=target_platform_from(args);return['ubuntu-x64']if'x64'in tp or'x86_64'in tp else['ubuntu-arm64']
	if platform=='linux':return['ubuntu-x64']
	return[]
def link_or_copy(src:Path,dst:Path)->None:
	if dst.exists():dst.unlink()
	try:os.link(src,dst)
	except OSError:shutil.copy2(src,dst)
def fetch_part(name:str,part:dict,cache_dir:Path,base_url:str,local_dir:str)->Path:
	expected_bytes=int(part['bytes']);expected_sha=str(part['sha256']).lower();cached=cache_dir/name
	if cached.is_file()and cached.stat().st_size==expected_bytes and sha256_file(cached)==expected_sha:return cached
	if local_dir:
		local_src=Path(local_dir)/name
		if local_src.is_file()and local_src.stat().st_size==expected_bytes and sha256_file(local_src)==expected_sha:link_or_copy(local_src,cached);return cached
	url=f"{base_url.rstrip('/')}/{name}";tmp=cache_dir/f"{name}.download";last_err:Exception|None=None
	for attempt in range(4):
		try:
			if tmp.exists():tmp.unlink()
			req=urllib.request.Request(url,headers={'User-Agent':'tangram-sandbox-fetcher'})
			with urllib.request.urlopen(req,timeout=180)as resp,tmp.open('wb')as out:shutil.copyfileobj(resp,out,length=4*1024*1024)
			if tmp.stat().st_size!=expected_bytes or sha256_file(tmp)!=expected_sha:raise ValueError(f"{name} 下载后大小或 SHA256 校验不一致")
			os.replace(tmp,cached);print(f"  [下载] {name} ({expected_bytes/1048576:.1f} MiB) 校验通过",flush=True);return cached
		except Exception as e:last_err=e;print(f"  [重试 {attempt+1}/4] {name}: {str(e)[:120]}",flush=True);time.sleep(2*(attempt+1))
	raise RuntimeError(f"沙箱分卷下载失败 {name}: {last_err}")
def stage(platform:str,args:list[str])->int:
	script_dir=Path(__file__).resolve().parent;repo_root=script_dir.parent;master=json.loads((script_dir/'sandbox_volumes_manifest.json').read_text(encoding='utf-8'));assets_dir=Path(os.environ.get('TGA_SANDBOX_ASSETS_DIR','')or repo_root/'frontend/assets/sandbox');cache_dir=Path(os.environ.get('TGA_SANDBOX_CACHE_DIR','')or repo_root/'build/sandbox-volumes');local_dir=os.environ.get('TGA_SANDBOX_LOCAL_PARTS_DIR','').strip();base_url=os.environ.get('TGA_SANDBOX_ASSET_BASE_URL','').strip()or master['download_base_url'];assets_dir.mkdir(parents=True,exist_ok=True);cache_dir.mkdir(parents=True,exist_ok=True);removed=0
	for f in assets_dir.iterdir():
		if f.is_file()and re.match('^ubuntu-.*\\.tar\\.(gz|xz)\\.\\d+$',f.name):f.unlink();removed+=1
	keys=select_keys(platform,args);manifest={'schema':2,'bundled_offline_assets':bool(keys),'distro':master['distro'],'proot_version':master['proot_version'],'offline_tts':master['offline_tts'],'proot':master['proot'],'rootfs':{}}
	if keys:
		needed:list[tuple[str,dict]]=[]
		for key in keys:
			if key not in master['rootfs']:raise RuntimeError(f"主清单缺少 {key}")
			spec=master['rootfs'][key]
			for part in spec['parts']:needed.append((part['name'],part))
		with concurrent.futures.ThreadPoolExecutor(max_workers=int(os.environ.get('TGA_SANDBOX_FETCH_JOBS','4')))as ex:cached_files=list(ex.map(lambda item:fetch_part(item[0],item[1],cache_dir,base_url,local_dir),needed))
		assert len(cached_files)==len(needed)
		for key in keys:spec=dict(master['rootfs'][key]);spec['format']='xz';manifest['rootfs'][key]=spec
		for(name,cached)in zip((item[0]for item in needed),cached_files):link_or_copy(cached,assets_dir/name)
	tmp_manifest=assets_dir/'manifest.json.tmp';tmp_manifest.write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf-8');os.replace(tmp_manifest,assets_dir/'manifest.json');total_mib=sum(int(manifest['rootfs'][k]['bytes'])for k in keys)/1048576;label=', '.join(keys)if keys else'无（该平台不使用内置 proot）';print(f"  [OK] 沙箱资产暂存完成：platform={platform} 内置架构=[{label}] 分卷压缩体积={total_mib:.1f} MiB（清理旧分卷 {removed} 个）",flush=True);return 0
def main(argv:list[str])->int:
	if not argv or argv[0]in('-h','--help'):print('用法: python3 scripts/stage_sandbox_assets.py <android|linux|windows|macos|ios> [--target-platform ...]');return 0 if argv else 2
	return stage(argv[0],argv[1:])
if __name__=='__main__':raise SystemExit(main(sys.argv[1:]))
