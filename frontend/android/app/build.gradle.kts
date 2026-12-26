import java.io.FileInputStream
import java.util.Properties
import com.android.build.api.dsl.ApplicationExtension
import org.gradle.api.execution.TaskExecutionGraph
import org.gradle.api.execution.TaskExecutionGraphListener
plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}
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
val vCode = maxOf(vMajor * 10_000_000 + vMinor * 100_000 + vPatch * 1_000 + vBuild, 1)
configure<ApplicationExtension> {
    namespace = "com.tangram.agent.tangram"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = "com.tangram.agent.tangram"
        minSdk = flutter.minSdkVersion
        targetSdk = 28
        versionCode = vCode
        versionName = vName
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }
    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = ksStoreFile
                storePassword = ksStorePassword
                keyAlias = ksKeyAlias
                keyPassword = ksKeyPassword
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
    }
    lint {
        disable += "ExpiredTargetSdkVersion"
        checkReleaseBuilds = false
        abortOnError = false
    }
}
val releaseBuildTaskNames = setOf(
    "assembleRelease",
    "bundleRelease",
    "packageRelease",
    "installRelease",
)
if (!hasReleaseSigning && gradle.startParameter.taskNames.any {
        it.substringAfterLast(':') in releaseBuildTaskNames
    }) {
    throw GradleException(signingHelp)
}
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
