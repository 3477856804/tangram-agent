import json;import re;import sys;from pathlib import Path;ROOT=Path(__file__).resolve().parent.parent;LIB=ROOT/'frontend'/'lib';GLASS=LIB/'design'/'tga_glass.dart';COMPOSER=LIB/'flai'/'flows'/'chat'/'widgets'/'composer_v2.dart';DRAWER=LIB/'flai'/'flows'/'sidebar'/'screens'/'sidebar_drawer.dart'
def _code_only(text:str)->str:
	out,i,n=[],0,len(text)
	while i<n:
		c=text[i]
		if c in'\'"':
			q=c;triple=text[i:i+3]==q*3;delim=q*(3 if triple else 1);i+=len(delim)
			while i<n and not text.startswith(delim,i):i+=2 if text[i]=='\\'else 1
			i+=len(delim);out.append('""');continue
		if text.startswith('//',i):j=text.find('\n',i);i=n if j<0 else j;continue
		if text.startswith('/*',i):j=text.find('*/',i+2);i=n if j<0 else j+2;continue
		out.append(c);i+=1
	return''.join(out)
def _nested_liquid(code:str)->int:
	compact=re.sub('\\s+','',code);hits=0
	for m in re.finditer('TgaLiquidGlass\\(',compact):
		start=m.end();depth,j=1,start
		while j<len(compact)and depth>0:
			ch=compact[j]
			if ch=='(':depth+=1
			elif ch==')':depth-=1
			elif depth>=1 and compact.startswith('TgaLiquidGlass(',j):
				hits+=1;k,inner=j+14,1
				while k<len(compact)and inner>0:inner+=(compact[k]=='(')-(compact[k]==')');k+=1
				j=k;continue
			j+=1
	return hits
def scan():
	issues=[]
	for path in sorted(LIB.rglob('*.dart')):
		raw=path.read_text(encoding='utf-8');text=_code_only(raw);rel=path.relative_to(ROOT).as_posix()
		if'BackdropFilter('in text and path!=GLASS:issues.append(f"{rel}: private BackdropFilter outside token layer")
		if'TgaLiquidGlass('in text and path!=GLASS:
			for m in re.finditer('blurSigma\\s*:',text):issues.append(f"{rel}: private blurSigma override")
		if _nested_liquid(text):issues.append(f"{rel}: literal nested TgaLiquidGlass")
		for banned in('0x990B1020','0xB8F4F8FF','prismRose','prismApricot'):
			if banned in raw:issues.append(f"{rel}: warm or heavy glass tint {banned}")
		if'TgaLiquidGlass('in text and re.search(r'TgaLiquidGlass\([^)]*opacity\s*:\s*0\.(1[6-9]|2\d)',re.sub('\\s+','',text)):issues.append(f"{rel}: heavy inner glass opacity override")
	text=_code_only(GLASS.read_text(encoding='utf-8'));expected={'defaultBlurSigma':'20','defaultSaturation':'1.35','panelOpacityLight':'0.04','panelOpacityDark':'0.02'}
	if re.search(r'if\(!enabled\)\{[^}]*bgBase',re.sub('\\s+','',text)):issues.append('tga_glass.dart: disabled glass falls back to opaque bgBase')
	for extra in('attachment_menu.dart','command_palette.dart'):
		for path in LIB.rglob(extra):
			code=_code_only(path.read_text(encoding='utf-8'))
			if'TgaLiquidGlass('in code:issues.append(f'{path.relative_to(ROOT).as_posix()}: inner TgaLiquidGlass duplicates sheet glass')
			if'Dialog('in code:issues.append(f'{path.relative_to(ROOT).as_posix()}: inner Dialog duplicates glass dialog')
	drawer= _code_only(DRAWER.read_text(encoding='utf-8'))
	if'TgaGlassStateSurface('not in drawer:issues.append('sidebar_drawer.dart: missing TgaGlassStateSurface hover/press layers')
	anchor=LIB/'design'/'tga_anchor_menu.dart'
	if'TgaGlassStateSurface('not in _code_only(anchor.read_text(encoding='utf-8')):issues.append('tga_anchor_menu.dart: missing glass state surface')
	if'enabled'not in _code_only(anchor.read_text(encoding='utf-8')):issues.append('tga_anchor_menu.dart: missing disabled menu item support')
	for(key,val)in expected.items():
		if not re.search(rf"{key}\s*=\s*{re.escape(val)}\b",text):issues.append(f"tga_glass.dart: missing token {key} = {val}")
	for banned in('blurRadius: 8','blurRadius: 20','spreadRadius: -1'):
		if re.sub('\\s+','',banned)in re.sub('\\s+','',text):issues.append(f"tga_glass.dart: legacy matte shadow {banned}")
	composer=_code_only(COMPOSER.read_text(encoding='utf-8'))
	if not re.search('borderless\\s*:\\s*true',composer):issues.append('composer_v2.dart: TextField missing borderless: true')
	if'OutlineInputBorder'in composer or'UnderlineInputBorder'in composer:issues.append('composer_v2.dart: second input border found')
	if'BackdropFilter'in DRAWER.read_text(encoding='utf-8'):issues.append('sidebar_drawer.dart: private BackdropFilter')
	bg=(LIB/'design'/'tga_background_layer.dart').read_text(encoding='utf-8')
	for color in('0xFFC3D4EE','0xFF2F7CF6','0xFF18B8D8','0xFF7A63E8','0xFFE056A8'):
		if color not in bg:issues.append(f"tga_background_layer.dart: missing aura color {color}")
	return{'passed':not issues,'issues':issues,'scanned_files':len(list(LIB.rglob('*.dart')))}
if __name__=='__main__':result=scan();print(json.dumps(result,ensure_ascii=False,indent=2));sys.exit(0 if result['passed']else 1)
