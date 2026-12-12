import java.io.FileInputStream
import java.util.Properties

// AGP 9.x 把 Project.android(Action<BaseAppModuleExtension>) 标记为编译级 ERROR，
// 即使 android.newDsl=false 也无法通过脚本编译。改用公共 DSL 接口 ApplicationExtension，
// 显式 configure 绕开已废弃的旧访问器重载；配置文件里的属性名与新 DSL 一一对应。
import com.android.build.api.dsl.ApplicationExtension
import org.gradle.api.execution.TaskExecutionGraph
import org.gradle.api.execution.TaskExecutionGraphListener

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---- release 签名材料解析 ----
// 优先级：环境变量 > frontend/android/local.properties > keystore.properties（CI 生成）。
// 四要素（storeFile / storePassword / keyAlias / keyPassword）缺一不可：
// 缺失时 release 构建直接给出清晰报错，绝不回退 debug 签名，也绝不产出未签名包。
val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.isFile) {
    FileInputStream(localPropertiesFile).use { localProperties.load(it) }
}
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("keystore.properties")
if (keystorePropertiesFile.isFile) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

fun signingValue(propKeys: List<String>, envKeys: List<String>): String? {
    for (k in envKeys) {
        System.getenv(k)?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
    }
    for (source in listOf(localProperties, keystoreProperties)) {
        for (k in propKeys) {
            source.getProperty(k)?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
        }
    }
    return null
}

val ksStoreFilePath = signingValue(
    listOf("storeFile", "androidKeystorePath"),
    listOf("TANGRAM_KEYSTORE_PATH", "ANDROID_KEYSTORE_PATH"),
)
val ksStoreFile = ksStoreFilePath?.let { rootProject.file(it) }
val ksStorePassword = signingValue(
    listOf("storePassword"),
    listOf("STORE_PASSWORD", "TANGRAM_KEYSTORE_PASSWORD"),
)
val ksKeyAlias = signingValue(
    listOf("keyAlias"),
    listOf("TANGRAM_KEY_ALIAS", "ANDROID_KEY_ALIAS"),
)
val ksKeyPassword = signingValue(
    listOf("keyPassword"),
    listOf("KEY_PASSWORD", "TANGRAM_KEY_PASSWORD"),
)

val missingSigning = mutableListOf<String>()
if (ksStoreFilePath.isNullOrEmpty()) {
    missingSigning += "storeFile"
} else if (ksStoreFile == null || !ksStoreFile.isFile) {
    missingSigning += "storeFile（文件不存在：${ksStoreFile?.absolutePath}）"
}
if (ksStorePassword.isNullOrEmpty()) missingSigning += "storePassword"
if (ksKeyAlias.isNullOrEmpty()) missingSigning += "keyAlias"
if (ksKeyPassword.isNullOrEmpty()) missingSigning += "keyPassword"
val hasReleaseSigning = missingSigning.isEmpty()
val signingHelp = """
    release 签名材料缺失：${missingSigning.joinToString("、")}
    请在 frontend/android/local.properties（本地）或 CI 环境变量中配置四要素：
      storeFile=keystore/tangram-release.jks
      storePassword=***
      keyAlias=tangram
      keyPassword=***
    环境变量：TANGRAM_KEYSTORE_PATH / STORE_PASSWORD / TANGRAM_KEY_ALIAS / KEY_PASSWORD
    安全要求：禁止回退 debug 签名，禁止产出未签名 release 包。
""".trimIndent()

// 版本单一真源：仓库根 VERSION（harness/version.py 校验的产品版本）。
// android/version.properties 只作为「CI 发版递增」的覆盖值：CI 写入非零
// major/minor/patch 时以它为准（保证 Play/OTA versionCode 单调递增），
// 否则回退到 VERSION。此前 version.properties 初始化为全 0，导致
// versionCode=0 被 AGP 直接判为非法，全新 checkout 无法出 release 包。
val versionProps = Properties()
val versionPropsFile = rootProject.file("version.properties")
if (versionPropsFile.exists()) {
    FileInputStream(versionPropsFile).use { versionProps.load(it) }
}
val pMajor = (versionProps.getProperty("major") ?: "0").trim().toInt()
val pMinor = (versionProps.getProperty("minor") ?: "0").trim().toInt()
val pPatch = (versionProps.getProperty("patch") ?: "0").trim().toInt()
val pBuild = (versionProps.getProperty("build") ?: "0").trim().toInt()

val repoVersionText = rootProject.file("../../VERSION")
    .takeIf { it.isFile }?.readText()?.trim().orEmpty()
val repoParts = repoVersionText.split(".")
val rMajor = repoParts.getOrNull(0)?.toIntOrNull() ?: 0
val rMinor = repoParts.getOrNull(1)?.toIntOrNull() ?: 0
val rPatch = repoParts.getOrNull(2)?.toIntOrNull() ?: 0

val propsInitialized = (pMajor + pMinor + pPatch) > 0
val vMajor = if (propsInitialized) pMajor else rMajor
val vMinor = if (propsInitialized) pMinor else rMinor
val vPatch = if (propsInitialized) pPatch else rPatch
val vBuild = pBuild
val vName = if (propsInitialized) {
    when {
        vPatch == 0 -> "$vMajor.$vMinor.0"
        vMinor == 0 -> "$vMajor.$vMinor.$vPatch"
        else -> String.format("%d.%d.%02d", vMajor, vMinor, vPatch)
    }
} else {
    repoVersionText.ifEmpty { "$vMajor.$vMinor.$vPatch" }
}
// versionCode 必须是正整数：全 0 的旧配置会让 assembleRelease 直接失败。
val vCode = maxOf(vMajor * 10_000_000 + vMinor * 100_000 + vPatch * 1_000 + vBuild, 1)

configure<ApplicationExtension> {
    namespace = "com.tangram.agent.tangram"
    compileSdk = 36 // tangram:compile-sdk-app
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.tangram.agent.tangram"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        // 沙箱终端「Debian 用户态（proot）」依赖：Android 10+ 对 targetSdk≥29
        // 的应用禁止 exec 私有目录里的文件（SELinux app_data_file noexec）。
        // 本 App 走自有 OTA 分发、不上 Google Play，故按 Termux 同款方案
        // 固定 targetSdk=28，使运行时下载/解包的 proot + rootfs 可执行。
        // 若改回 flutter.targetSdkVersion，安卓本地 apt 链路将不可用
        // （沙箱终端会如实报错并引导用「远端沙箱（SSH）」）。
        targetSdk = 28
        versionCode = vCode
        versionName = vName
        // 通用包：arm64-v8a（主流真机 + 端侧 llama.cpp 原生库）与 armeabi-v7a
        // （老设备，核心功能可用；端侧 GGUF 推理仅在 arm64 提供预编译库）。
        // x86/x86_64 不纳入：llamadart 无对应 Android 预编译库，只会在构建期
        // 触发联网下载或直接失败。
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    signingConfigs {
        // 固定 release keystore（OTA 覆盖安装的前提：新旧 APK 必须同签名）。
        // 仅在四要素齐全时创建；缺失时不做任何回退。
        if (hasReleaseSigning) {
            create("release") {
                storeFile = ksStoreFile
                storePassword = ksStorePassword
                keyAlias = ksKeyAlias
                keyPassword = ksKeyPassword
                // v2 + v3 由 AGP 产出；v1(JAR) 在 minSdk>=24 时被 apksigner 判为多余而跳过，
                // 不能依赖 enableV1Signing。侧载安装器需要的 v1 由 CI 交付环节用
                // apksigner sign --min-sdk-version 23 三签补齐（同密钥，证书指纹不变）。
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            // 严禁用 debug 签名顶替 release：缺少完整签名材料时，
            // 下方发布防呆会让 release 构建直接失败，而不是产出假包。
            signingConfig = signingConfigs.findByName("release")
        }
    }

    lint {
        // 本 App 走自有 OTA 分发、不上 Google Play；targetSdk=28 是沙箱
        // proot 用户态可执行的硬前提，禁用「targetSdk 过期」这条 Play 专用 lint。
        disable += "ExpiredTargetSdkVersion"
        // release 构建不跑 lintVital：AGP 自带的 lint 在解析依赖里的 JavaDoc
        // 时会抛 NoSuchMethodError（JavaDocParser.parseDataItem）直接把构建打断，
        // 与被检代码无关。静态检查由 `flutter analyze` + 单测承担。
        checkReleaseBuilds = false
        abortOnError = false
    }
}

// 发布防呆：任何 release 构建缺少签名材料都立即失败，绝不产出未签名包，
// 也绝不用 debug 签名顶替 release。覆盖 APK / AAB / 直接安装等全部入口。
val releaseBuildTaskNames = setOf(
    "assembleRelease",
    "bundleRelease",
    "packageRelease",
    "installRelease",
)

// 快速失败：flutter build apk/appbundle --release 会在配置阶段就报错，
// 不必等到构建末尾才发现没有签名。
if (!hasReleaseSigning && gradle.startParameter.taskNames.any {
        it.substringAfterLast(':') in releaseBuildTaskNames
    }) {
    throw GradleException(signingHelp)
}

// 兜底：即使通过 `gradle build` 等聚合任务间接触发 release，也在执行前失败。
// Gradle 9 的 whenReady 只暴露 Closure 重载（Action 重载已被移除），Kotlin lambda
// 无法匹配；改用类型明确的 TaskExecutionGraphListener，行为等价且可编译。
gradle.taskGraph.addTaskExecutionGraphListener(object : TaskExecutionGraphListener {
    override fun graphPopulated(graph: TaskExecutionGraph) {
        val releaseTask = graph.allTasks.firstOrNull { task ->
            task.project == project && task.name in releaseBuildTaskNames
        }
        if (!hasReleaseSigning && releaseTask != null) {
            throw GradleException(signingHelp)
        }
    }
})

tasks.matching { it.name in releaseBuildTaskNames }.configureEach {
    doFirst {
        if (!hasReleaseSigning) throw GradleException(signingHelp)
    }
}

dependencies {
    // MainActivity 的 installApk 用 androidx.core FileProvider 生成 content:// URI。
    implementation("androidx.core:core-ktx:1.13.1")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
