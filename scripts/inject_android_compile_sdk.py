from __future__ import annotations;import argparse;import re;import sys;import tempfile;from pathlib import Path;APP_MARKER='tangram:compile-sdk-app';ROOT_MARKER='tangram:compile-sdk-plugins';COMPILE_SDK=36;PLUGIN_BLOCK='// {marker} (generated)\n// 统一所有 Flutter 插件子模块的 compileSdk：部分老插件把 compileSdk 写死为 34，\n// 与 flutter_plugin_android_lifecycle(36) 的 AAR metadata 要求冲突。\n// 反射同时覆盖旧 DSL (BaseExtension) 与新 DSL (CommonExtension)。\ngradle.beforeProject(org.gradle.api.Action<org.gradle.api.Project> {{\n    afterEvaluate(org.gradle.api.Action<org.gradle.api.Project> {{\n        val androidExt = extensions.findByName("android")\n        if (androidExt != null) {{\n            val cls = androidExt.javaClass\n            for (sig in listOf(\n                "setCompileSdk|int",\n                "setCompileSdk|java.lang.Integer",\n                "compileSdkVersion|int",\n                "compileSdkVersion|java.lang.Integer",\n                "setCompileSdkVersion|int"\n            )) {{\n                val parts = sig.split("|")\n                val param: Class<*> =\n                    if (parts[1] == "int") java.lang.Integer.TYPE\n                    else java.lang.Integer::class.java\n                try {{\n                    cls.getMethod(parts[0], param).invoke(androidExt, {sdk})\n                }} catch (_: Throwable) {{\n                }}\n            }}\n        }}\n    }})\n}})\n'.format(marker=ROOT_MARKER,sdk=COMPILE_SDK)
def inject_app(android_dir:Path)->tuple[bool,str]:
	p=android_dir/'app/build.gradle.kts'
	if not p.is_file():return False,'未找到 app/build.gradle.kts'
	text=p.read_text(encoding='utf-8')
	if APP_MARKER in text:return True,'app compileSdk 已固定（跳过）'
	new,n1=re.subn('compileSdk\\s*=\\s*(?:flutter\\.compileSdkVersion|\\d+)',f"compileSdk = {COMPILE_SDK} // {APP_MARKER}",text,count=1)
	if n1==0:return False,'未找到 compileSdk 声明（模板可能已变更）'
	new,n2=re.subn('targetSdk\\s*=\\s*flutter\\.targetSdkVersion',f"targetSdk = {COMPILE_SDK} // {APP_MARKER}",new,count=1);p.write_text(new,encoding='utf-8');return True,f"app compileSdk -> {COMPILE_SDK}（替换 compileSdk {n1} 处、targetSdk {n2} 处）"
def inject_root(android_dir:Path)->tuple[bool,str]:
	p=android_dir/'build.gradle.kts'
	if not p.is_file():return False,'未找到根 build.gradle.kts'
	text=p.read_text(encoding='utf-8');marker_line='// '+ROOT_MARKER
	if marker_line in text:
		idx=text.find(marker_line);tail=text[idx:]
		if'gradle.beforeProject'in tail and'org.gradle.api.Action'in tail and'val androidExt = extensions.findByName'in tail:return True,'插件 compileSdk 覆盖已注入（跳过）'
		text=text[:idx].rstrip('\n')+'\n'
	new=PLUGIN_BLOCK+'\n'+text.lstrip('\n');p.write_text(new,encoding='utf-8');return True,f"根构建注入 beforeProject compileSdk={COMPILE_SDK} 覆盖"
def inject(android_dir:Path,*,check_only:bool=False)->int:
	app=android_dir/'app/build.gradle.kts';root=android_dir/'build.gradle.kts'
	if not app.is_file()or not root.is_file():print('  [FAIL] 未找到 app/build.gradle.kts 或 build.gradle.kts');return 1
	if check_only:at=app.read_text(encoding='utf-8');rt=root.read_text(encoding='utf-8');ok=APP_MARKER in at and re.search(rf"compileSdk\s*=\s*{COMPILE_SDK}\b",at)is not None and'flutter.compileSdkVersion'not in at and ROOT_MARKER in rt and'gradle.beforeProject'in rt and'org.gradle.api.Action'in rt and'afterEvaluate'in rt and'val androidExt = extensions.findByName'in rt and f"invoke(androidExt, {COMPILE_SDK})"in rt;print(f"  [{'OK 'if ok else'FAIL'}] compileSdk 统一校验：{android_dir}");return 0 if ok else 1
	results=[inject_app(android_dir),inject_root(android_dir)]
	for(ok,msg)in results:print(f"  [{'OK 'if ok else'FAIL'}] {msg}")
	return 0 if all(ok for(ok,_)in results)else 1
def _self_test()->int:
	checks:list[tuple[str,bool]]=[]
	with tempfile.TemporaryDirectory()as td:android=Path(td)/'android';(android/'app').mkdir(parents=True);app=android/'app/build.gradle.kts';root=android/'build.gradle.kts';app.write_text('android {\n    namespace = "com.tangram.agent.tangram"\n    compileSdk = flutter.compileSdkVersion\n    ndkVersion = flutter.ndkVersion\n    defaultConfig {\n        minSdk = flutter.minSdkVersion\n        targetSdk = flutter.targetSdkVersion\n    }\n}\n',encoding='utf-8');root.write_text('allprojects {\n    repositories { mavenCentral() }\n}\n',encoding='utf-8');rc1=inject(android);at=app.read_text(encoding='utf-8');checks.append(('模板首次注入返回 0',rc1==0));checks.append(('app compileSdk 固定为 36',f"compileSdk = {COMPILE_SDK}"in at));checks.append(('app targetSdk 模板固定为 36',f"targetSdk = {COMPILE_SDK}"in at));checks.append(('移除 flutter.compileSdkVersion','flutter.compileSdkVersion'not in at));checks.append(('保留 minSdk 跟随 Flutter','flutter.minSdkVersion'in at));rc2=inject(android);at2=app.read_text(encoding='utf-8');checks.append(('二次注入返回 0',rc2==0));checks.append(('app 标记不重复',at2.count(APP_MARKER)==2));checks.append(('--check 校验通过',inject(android,check_only=True)==0))
	with tempfile.TemporaryDirectory()as td:android=Path(td)/'android';(android/'app').mkdir(parents=True);app=android/'app/build.gradle.kts';root=android/'build.gradle.kts';app.write_text('configure<ApplicationExtension> {\n    compileSdk = 36\n    defaultConfig {\n        targetSdk = 28\n    }\n}\n',encoding='utf-8');root.write_text('allprojects { repositories { mavenCentral() } }\n',encoding='utf-8');rc_pre=inject(android);at_pre=app.read_text(encoding='utf-8');checks.append(('预置 compileSdk=36 时返回 0',rc_pre==0));checks.append(('预置 compileSdk 补上标记',APP_MARKER in at_pre));checks.append(('保留显式 targetSdk = 28 不被改写','targetSdk = 28'in at_pre and f"targetSdk = {COMPILE_SDK}"not in at_pre));checks.append(('预置场景二次注入幂等返回 0',inject(android)==0 and app.read_text(encoding='utf-8').count(APP_MARKER)==1));checks.append(('预置场景 --check 通过',inject(android,check_only=True)==0))
	with tempfile.TemporaryDirectory()as td:android=Path(td)/'android';(android/'app').mkdir(parents=True);(android/'app/build.gradle.kts').write_text('android {\n    namespace = "x"\n}\n',encoding='utf-8');(android/'build.gradle.kts').write_text('allprojects {}\n',encoding='utf-8');checks.append(('完全缺失 compileSdk 时返回 1',inject(android)==1))
	for(label,ok)in checks:print(f"  [{'OK 'if ok else'FAIL'}] {label}")
	return 0 if all(ok for(_,ok)in checks)else 1
def main(argv:list[str]|None=None)->int:
	p=argparse.ArgumentParser(description='Android compileSdk 统一注入（幂等）');p.add_argument('android_dir',nargs='?',help='frontend/android 目录');p.add_argument('--check',action='store_true');p.add_argument('--self-test',action='store_true');args=p.parse_args(argv)
	if args.self_test:return _self_test()
	if not args.android_dir:print('错误：需要提供 android_dir，或用 --self-test',file=sys.stderr);return 2
	return inject(Path(args.android_dir),check_only=args.check)
if __name__=='__main__':raise SystemExit(main())
