from __future__ import annotations;import hashlib;import os;import sys;import zipfile;from pathlib import Path;_DEFAULT_EXCLUDED_SUFFIXES='.so',
def _sha256(path:Path)->str:
	h=hashlib.sha256()
	with path.open('rb')as fh:
		for chunk in iter(lambda:fh.read(1<<20),b''):h.update(chunk)
	return h.hexdigest()
def pack(release_dir:Path,out_zip:Path,excluded_suffixes:tuple[str,...]=_DEFAULT_EXCLUDED_SUFFIXES)->dict:
	if not release_dir.is_dir():raise SystemExit(f"错误：Release 目录不存在：{release_dir}")
	exe=release_dir/'tangram.exe'
	if not exe.is_file():raise SystemExit(f"错误：{release_dir} 下没有 tangram.exe，构建未成功？")
	out_zip.parent.mkdir(parents=True,exist_ok=True);included=0;excluded=0;excluded_bytes=0;total_bytes=0
	with zipfile.ZipFile(out_zip,'w',zipfile.ZIP_DEFLATED,compresslevel=9)as zf:
		for(root,_dirs,files)in os.walk(release_dir):
			for name in sorted(files):
				src=Path(root)/name;rel=src.relative_to(release_dir);top_level=len(rel.parts)==1
				if top_level and name.lower().endswith(excluded_suffixes):excluded+=1;excluded_bytes+=src.stat().st_size;continue
				zf.write(src,rel.as_posix());included+=1;total_bytes+=src.stat().st_size
		written=set(zf.namelist())
	required='tangram.exe','data/app.so','data/icudtl.dat';missing=[n for n in required if n not in written]
	if missing:out_zip.unlink(missing_ok=True);raise SystemExit(f"错误：便携包缺少启动必需文件 {missing}，已删除坏包")
	size=out_zip.stat().st_size;return{'zip':out_zip,'included':included,'excluded':excluded,'source_bytes':total_bytes,'excluded_bytes':excluded_bytes,'zip_bytes':size,'sha256':_sha256(out_zip)}
def main(argv:list[str])->int:
	args=[a for a in argv[1:]if not a.startswith('--')]
	if len(args)!=2:print(__doc__);return 2
	suffixes=_DEFAULT_EXCLUDED_SUFFIXES
	for a in argv[1:]:
		if a.startswith('--exclude-suffix='):suffixes=a.split('=',1)[1],
	info=pack(Path(args[0]),Path(args[1]),suffixes);mb=1024*1024;print(f"  [OK ] 便携包: {info['zip']}");print(f"         条目 {info['included']} 个 / 源 {info['source_bytes']/mb:.1f} MB → 压缩后 {info['zip_bytes']/mb:.1f} MB")
	if info['excluded']:print(f"  [SKIP] 已排除 {info['excluded']} 个 Windows 无法加载的 ELF 库（{info['excluded_bytes']/mb:.1f} MB，未删除原文件）")
	print(f"         SHA256 {info['sha256']}");return 0
if __name__=='__main__':raise SystemExit(main(sys.argv))
