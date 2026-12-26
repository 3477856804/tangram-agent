from __future__ import annotations;import argparse;import re;import sys;import tempfile;from pathlib import Path;MARKER='tangram:device_file_access';CHANNEL='tangram/device_files';PERMISSIONS:list[tuple[str,str|None]]=[('android.permission.READ_EXTERNAL_STORAGE','32'),('android.permission.WRITE_EXTERNAL_STORAGE','32'),('android.permission.MANAGE_EXTERNAL_STORAGE',None)];PLUGIN_TEMPLATE='// {marker} (generated, do not edit by hand)\npackage {pkg}\n\nimport android.app.Activity\nimport android.content.Context\nimport android.content.Intent\nimport android.content.pm.PackageManager\nimport android.net.Uri\nimport android.os.Build\nimport android.os.Environment\nimport androidx.core.content.ContextCompat\nimport io.flutter.embedding.engine.FlutterEngine\nimport io.flutter.plugin.common.MethodChannel\n\n/** 设备文件访问授权通道：与 Dart 侧 device_file_platform.dart 约定一致。 */\nclass DeviceFileAccessPlugin(private val activity: Activity) {{\n    companion object {{\n        const val CHANNEL = "{channel}"\n    }}\n\n    fun register(flutterEngine: FlutterEngine) {{\n        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)\n            .setMethodCallHandler {{ call, result ->\n                when (call.method) {{\n                    "checkAccess" -> result.success(hasAllFilesAccess())\n                    "requestAccess" -> {{ openAllFilesSettings(); result.success(hasAllFilesAccess()) }}\n                    "storageRoots" -> result.success(storageRoots())\n                    else -> result.notImplemented()\n                }}\n            }}\n    }}\n\n    /** Android 11+ 判定「所有文件访问」；旧版本回落到 READ/WRITE 权限。 */\n    private fun hasAllFilesAccess(): Boolean {{\n        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {{\n            Environment.isExternalStorageManager()\n        }} else {{\n            ContextCompat.checkSelfPermission(activity,\n                android.Manifest.permission.READ_EXTERNAL_STORAGE) ==\n                PackageManager.PERMISSION_GRANTED\n        }}\n    }}\n\n    /** 引导用户到系统「所有文件访问」设置页；返回 App 后由 Dart 侧重新 check。 */\n    private fun openAllFilesSettings() {{\n        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {{\n            try {{\n                val intent = Intent(\n                    android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,\n                    Uri.parse("package:" + activity.packageName))\n                activity.startActivity(intent)\n            }} catch (_: Exception) {{\n                val fallback = Intent(\n                    android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)\n                activity.startActivity(fallback)\n            }}\n        }}\n    }}\n\n    /** 真实共享存储根目录，授权后供 Dart 侧作为可访问根。 */\n    private fun storageRoots(): List<Map<String, Any>> {{\n        val base = Environment.getExternalStorageDirectory().absolutePath\n        return listOf(\n            mapOf("path" to base, "label" to "设备共享存储", "writable" to true),\n            mapOf("path" to "$base/Download", "label" to "下载", "writable" to true),\n            mapOf("path" to "$base/DCIM", "label" to "相册", "writable" to true),\n            mapOf("path" to "$base/Documents", "label" to "文档", "writable" to true),\n            mapOf("path" to activity.filesDir.absolutePath,\n                  "label" to "App 私有目录", "writable" to true)\n        )\n    }}\n}}\n';REGISTER_SNIPPET_TEMPLATE='    // {marker} (generated)\n    override fun configureFlutterEngine(flutterEngine: io.flutter.embedding.engine.FlutterEngine) {{\n        super.configureFlutterEngine(flutterEngine)\n        DeviceFileAccessPlugin(this).register(flutterEngine)\n    }}\n'
def _find_manifest(android_dir:Path)->Path|None:candidates=list(android_dir.rglob('app/src/main/AndroidManifest.xml'));return candidates[0]if candidates else None
def _find_main_activity(android_dir:Path)->Path|None:
	for pattern in('MainActivity.kt','MainActivity.java'):
		found=[p for p in android_dir.rglob(pattern)if'generated'not in str(p)]
		if found:return found[0]
	return None
def _package_of(main_activity:Path)->str|None:text=main_activity.read_text(encoding='utf-8');m=re.search('^package\\s+([\\w.]+)',text,re.MULTILINE);return m.group(1)if m else None
def inject_manifest(manifest:Path)->tuple[bool,str]:
	text=manifest.read_text(encoding='utf-8')
	if MARKER in text:return True,'manifest 已注入（跳过）'
	add_lines:list[str]=[]
	for(name,max_sdk)in PERMISSIONS:
		if f'android:name="{name}"'in text:continue
		if max_sdk:add_lines.append(f'    <uses-permission android:name="{name}" android:maxSdkVersion="{max_sdk}" />')
		else:add_lines.append(f'    <uses-permission android:name="{name}" />')
	if add_lines:
		block=f"    <!-- {MARKER} -->\n"+'\n'.join(add_lines)+'\n';m=re.search('(<manifest\\b[^>]*>)',text)
		if not m:return False,'未找到 <manifest> 开标签'
		text=text[:m.end()]+'\n'+block+text[m.end():]
	if'requestLegacyExternalStorage'not in text:
		m=re.search('<application\\b([^>]*)>',text)
		if m and'requestLegacyExternalStorage'not in m.group(1):attrs=m.group(1);new_open=f'<application{attrs} android:requestLegacyExternalStorage="true">';text=text[:m.start()]+new_open+text[m.end():]
	if MARKER not in text and not any(f'android:name="{n}"'in text for(n,_)in PERMISSIONS):return False,'权限注入未生效'
	manifest.write_text(text,encoding='utf-8');return True,'manifest 权限已注入'
def _plugin_dir_for(main_activity:Path,pkg:str)->Path:return main_activity.parent
def inject_plugin(main_activity:Path,pkg:str)->tuple[bool,str]:
	target=_plugin_dir_for(main_activity,pkg)/'DeviceFileAccessPlugin.kt'
	if target.exists()and MARKER in target.read_text(encoding='utf-8'):return True,'Kotlin 插件已存在（跳过）'
	content=PLUGIN_TEMPLATE.format(marker=MARKER,pkg=pkg,channel=CHANNEL);target.write_text(content,encoding='utf-8');return True,f"Kotlin 插件已写入 {target.name}"
def inject_main_activity(main_activity:Path)->tuple[bool,str]:
	if main_activity.suffix!='.kt':return False,'MainActivity 非 Kotlin（.java），需手工注册 DeviceFileAccessPlugin'
	text=main_activity.read_text(encoding='utf-8')
	if MARKER in text:return True,'MainActivity 已注册（跳过）'
	snippet=REGISTER_SNIPPET_TEMPLATE.format(marker=MARKER);m3=re.search('(super\\.configureFlutterEngine\\s*\\(\\s*flutterEngine\\s*\\)\\s*\\n)',text)
	if m3:ins=f"        // {MARKER} (generated)\n        DeviceFileAccessPlugin(this).register(flutterEngine)\n";text=text[:m3.end()]+ins+text[m3.end():];main_activity.write_text(text,encoding='utf-8');return True,'MainActivity 已在现有 override 中注册插件'
	m=re.search('(class\\s+MainActivity[^{]*\\{)',text)
	if m:text=text[:m.end()]+'\n'+snippet+text[m.end():];main_activity.write_text(text,encoding='utf-8');return True,'MainActivity 已注册插件（已有类体）'
	m2=re.search('(class\\s+MainActivity\\s*:\\s*FlutterActivity\\s*\\(\\s*\\))',text)
	if m2:head=m2.group(1);text=text[:m2.start()]+head+' {\n'+snippet+'}\n'+text[m2.end():];main_activity.write_text(text,encoding='utf-8');return True,'MainActivity 已注册插件（补齐类体）'
	return False,'未找到 MainActivity 类声明（模板可能变化，需人工确认）'
def inject(android_dir:Path,*,check_only:bool=False)->int:
	manifest=_find_manifest(android_dir);main_activity=_find_main_activity(android_dir);problems:list[str]=[]
	if manifest is None:problems.append('未找到 app/src/main/AndroidManifest.xml')
	if main_activity is None:problems.append('未找到 MainActivity.kt/.java')
	if problems:
		for p in problems:print(f"  [FAIL] {p}")
		return 1
	pkg=_package_of(main_activity)
	if not pkg:print('  [FAIL] 无法从 MainActivity 解析 package');return 1
	if check_only:text=manifest.read_text(encoding='utf-8');plugin=main_activity.parent/'DeviceFileAccessPlugin.kt';ok=MARKER in text and all(f'android:name="{n}"'in text for(n,_)in PERMISSIONS)and plugin.exists()and MARKER in main_activity.read_text(encoding='utf-8');print('  [{}] 注入校验：{}'.format('OK 'if ok else'FAIL',android_dir));return 0 if ok else 1
	results=[inject_manifest(manifest),inject_plugin(main_activity,pkg),inject_main_activity(main_activity)]
	for(ok,msg)in results:print(f"  [{'OK 'if ok else'WARN'}] {msg}")
	return 0 if all(ok for(ok,_)in results)else 1
def _self_test()->int:
	checks:list[tuple[str,bool]]=[]
	with tempfile.TemporaryDirectory()as td:
		android=Path(td)/'android';pkg='com.example.tangram';src=android/'app/src/main';kotlin=src/'kotlin'/Path(pkg.replace('.','/'));kotlin.mkdir(parents=True);manifest=src/'AndroidManifest.xml';manifest.write_text('<?xml version="1.0" encoding="utf-8"?>\n<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.example.tangram">\n    <application android:label="tangram" android:name="${applicationName}">\n        <activity android:name=".MainActivity" />\n    </application>\n</manifest>\n',encoding='utf-8');main_activity=kotlin/'MainActivity.kt';main_activity.write_text(f"""package {pkg}

import io.flutter.embedding.android.FlutterActivity

class MainActivity: FlutterActivity()
""",encoding='utf-8');rc1=inject(android);text=manifest.read_text(encoding='utf-8');checks.append(('首次注入返回 0',rc1==0));checks.append(('含 MANAGE_EXTERNAL_STORAGE','android:name="android.permission.MANAGE_EXTERNAL_STORAGE"'in text));checks.append(('含 READ/WRITE maxSdk','android:maxSdkVersion="32"'in text));checks.append(('含 requestLegacyExternalStorage','requestLegacyExternalStorage="true"'in text));plugin=kotlin/'DeviceFileAccessPlugin.kt';checks.append(('Kotlin 插件生成',plugin.exists()))
		if plugin.exists():pt=plugin.read_text(encoding='utf-8');checks.append(('插件含 channel 约定',CHANNEL in pt));checks.append(('插件含 isExternalStorageManager','isExternalStorageManager'in pt))
		checks.append(('MainActivity 含注册','configureFlutterEngine'in main_activity.read_text(encoding='utf-8')));checks.append(('--check 通过',inject(android,check_only=True)==0));mt1=main_activity.read_text(encoding='utf-8');count_before=mt1.count('configureFlutterEngine');rc2=inject(android);text2=manifest.read_text(encoding='utf-8');mt2=main_activity.read_text(encoding='utf-8');checks.append(('二次注入返回 0',rc2==0));checks.append(('权限不重复',text2.count('MANAGE_EXTERNAL_STORAGE')==1));checks.append(('注册不重复（二次注入计数不变）',mt2.count('configureFlutterEngine')==count_before))
	passed=sum(1 for(_,v)in checks if v)
	for(name,v)in checks:print(f"  [{'OK 'if v else'FAIL'}] {name}")
	print(f"InjectAndroidPermissions self-test: {passed}/{len(checks)} passed");return 0 if passed==len(checks)else 1
def main(argv:list[str]|None=None)->int:
	ap=argparse.ArgumentParser(description='幂等注入 Android 所有文件访问能力');ap.add_argument('android_dir',nargs='?',help='frontend/android 目录');ap.add_argument('--check',action='store_true',help='仅校验是否已注入');ap.add_argument('--self-test',action='store_true',help='临时目录自测注入与幂等');args=ap.parse_args(argv)
	if args.self_test:return _self_test()
	if not args.android_dir:ap.error('需要 android_dir 或 --self-test')
	android=Path(args.android_dir)
	if not android.is_dir():print(f"  [FAIL] 目录不存在：{android}");return 1
	return inject(android,check_only=args.check)
if __name__=='__main__':sys.exit(main())
