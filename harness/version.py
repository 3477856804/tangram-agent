from __future__ import annotations;import re;from pathlib import Path;PRODUCT_NAME='tangram-agent';FROZEN_VERSION='0.0.11';_REPO_ROOT=Path(__file__).resolve().parent.parent
def version_file(root:Path|str|None=None)->Path:return Path(root or _REPO_ROOT)/'VERSION'
def read_version(root:Path|str|None=None)->str:
	p=version_file(root)
	if not p.is_file():return FROZEN_VERSION
	return p.read_text(encoding='utf-8').strip()or FROZEN_VERSION
PRODUCT_VERSION=read_version();PRODUCT_VERSION_SITES:dict[str,str]={'VERSION':'^\\s*([0-9]+\\.[0-9]+\\.[0-9]+)\\s*$','frontend/pubspec.yaml':'^version:\\s*([0-9]+\\.[0-9]+\\.[0-9]+)','frontend/lib/app_version.dart':"defaultValue:\\s*'([0-9]+\\.[0-9]+\\.[0-9]+)'",'backend/pyproject.toml':'^version\\s*=\\s*"([0-9]+\\.[0-9]+\\.[0-9]+)"',"backend/app/__init__.py":r"__version__\s*=\s*['\"]([0-9]+\.[0-9]+\.[0-9]+)['\"]"}
def version_sites(root:Path|str|None=None)->dict[str,str]:
	base=Path(root or _REPO_ROOT);out:dict[str,str]={}
	for(rel,pattern)in PRODUCT_VERSION_SITES.items():
		path=base/rel
		if not path.is_file():out[rel]='MISSING';continue
		m=re.search(pattern,path.read_text(encoding='utf-8'),re.MULTILINE);out[rel]=m.group(1)if m else'NOT-FOUND'
	return out
def assert_version_frozen(root:Path|str|None=None)->str:base=Path(root or _REPO_ROOT);current=read_version(base);mismatches=[f"{rel}: {found} != VERSION({current})"for(rel,found)in version_sites(base).items()if found!=current];assert not mismatches,'产品版本声明不一致：\n  '+'\n  '.join(mismatches);return current
