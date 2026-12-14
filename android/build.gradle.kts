allprojects {
    repositories {
        // 阿里云镜像排在前面：Actions 的出口 IP 被 Maven Central 限流（429）时，
        // 官方仓库一旦报错就会被 Gradle 整条禁用，退回镜像能正常解析。
        maven("https://maven.aliyun.com/repository/google")
        maven("https://maven.aliyun.com/repository/central")
        maven("https://maven.aliyun.com/repository/public")
        google()
        mavenCentral()
    }
}

// 部分 Flutter 插件（如 wasm_run_flutter 0.1.x）尚未在自身
// android/build.gradle 中声明 namespace，AGP 8 会直接构建失败。
// 在工程层为所有未声明 namespace 的 Android library 补一个稳定值。
subprojects {
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.gradle.LibraryExtension> {
            if (namespace.isNullOrEmpty()) {
                namespace = if (project.name == "wasm_run_flutter") {
                    // 0.1.x 的 AndroidManifest 仍带 package 属性，必须与
                    // namespace 一致，否则 AGP 8 在 processDebugManifest 报错。
                    "com.example.wasm_run_flutter"
                } else {
                    "com.kingmc.mintmusic." +
                        project.name.replace(Regex("[^A-Za-z0-9_]"), "_")
                }
            }
        }
    }
    // wasm_run_flutter 0.1.x 在自身 build.gradle 里写死 NDK 21.4.7075529，
    // 必须在插件脚本求值完成后再覆盖，否则会被插件原值重新写回。
    afterEvaluate {
        if (plugins.hasPlugin("com.android.library")) {
            extensions.configure<com.android.build.gradle.LibraryExtension> {
                ndkVersion = "28.2.13676358"
                // 插件的 AAR 元数据要求使用方 compileSdk >= 34/36，
                // 而部分插件自身仍停在 34，统一抬到 36 以满足校验。
                compileSdk = 36
                defaultConfig.minSdk = maxOf(defaultConfig.minSdk ?: 21, 21)
            }
            // AGP 9 的 Lint 在分析第三方插件时因其内置 JavaDocParser 与
            // Kotlin 2.4 不兼容而抛 NoSuchMethodError，与项目代码无关，
            // release 构建直接跳过这些库模块的 lint 任务。
            project.tasks.matching { it.name.startsWith("lint") }.configureEach {
                enabled = false
            }
        }
    }
}

val newBuildDir = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    if (project.name == "app") {
        val newSubprojectBuildDir = newBuildDir.dir(project.name)
        project.layout.buildDirectory.value(newSubprojectBuildDir)
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
