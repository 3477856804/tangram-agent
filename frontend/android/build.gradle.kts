gradle.beforeProject(org.gradle.api.Action<org.gradle.api.Project> {
    afterEvaluate(org.gradle.api.Action<org.gradle.api.Project> {
        val androidExt = extensions.findByName("android")
        if (androidExt != null) {
            val cls = androidExt.javaClass
            for (sig in listOf(
                "setCompileSdk|int",
                "setCompileSdk|java.lang.Integer",
                "compileSdkVersion|int",
                "compileSdkVersion|java.lang.Integer",
                "setCompileSdkVersion|int"
            )) {
                val parts = sig.split("|")
                val param: Class<*> =
                    if (parts[1] == "int") java.lang.Integer.TYPE
                    else java.lang.Integer::class.java
                try {
                    cls.getMethod(parts[0], param).invoke(androidExt, 36)
                } catch (_: Throwable) {
                }
            }
        }
    })
})
allprojects {
    repositories {
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/gradle-plugin") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
        google()
        mavenCentral()
        gradlePluginPortal()
}
}
val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)
subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
    afterEvaluate {
        val androidExt = extensions.findByName("android") ?: return@afterEvaluate
        val setters = listOf(
            runCatching { androidExt.javaClass.getMethod("compileSdkVersion", Integer.TYPE) }.getOrNull(),
            runCatching { androidExt.javaClass.getMethod("setCompileSdkVersion", Integer.TYPE) }.getOrNull(),
            runCatching { androidExt.javaClass.getMethod("setCompileSdk", Integer::class.java) }.getOrNull(),
        ).filterNotNull()
        for (m in setters) {
            try {
                m.invoke(androidExt, 36)
                break
            } catch (_: Exception) {
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}
tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
