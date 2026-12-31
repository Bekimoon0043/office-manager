import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.roborazzi)
}

fun properties(path: String) = Properties().apply {
    val file = rootProject.file(path)
    if (file.exists()) file.reader().use { load(it) }
}

// The same public settings as the website. They come from android/local.properties, or from the website's
// .env.local, of which only the NEXT_PUBLIC_ values are read. The service key never belongs in an app.
val local = properties("local.properties")
val web: Map<String, String> = rootProject.file("../.env.local").takeIf { it.exists() }?.readLines().orEmpty()
    .map { it.trim().removePrefix("\uFEFF") }.filter { it.startsWith("NEXT_PUBLIC_") && "=" in it }
    .associate { it.substringBefore("=").trim() to it.substringAfter("=").trim().trim('"', '\'') }

fun setting(name: String, vararg env: String) =
    local.getProperty(name)?.trim()?.ifEmpty { null } ?: env.firstNotNullOfOrNull { web[it]?.ifEmpty { null } } ?: ""

val supabaseUrl = setting("supabase.url", "NEXT_PUBLIC_SUPABASE_URL")
val supabaseKey = setting("supabase.key", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "NEXT_PUBLIC_SUPABASE_ANON_KEY")
val webUrl = setting("web.url").ifEmpty { "https://office-manager-production.up.railway.app" }
val signing = properties("keystore/release.properties")

fun quoted(value: String) = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

android {
    namespace = "com.luxurycon.office"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.luxurycon.office"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "1.0.0"
        buildConfigField("String", "SUPABASE_URL", quoted(supabaseUrl))
        buildConfigField("String", "SUPABASE_KEY", quoted(supabaseKey))
        buildConfigField("String", "WEB_URL", quoted(webUrl))
    }

    signingConfigs {
        if (signing.isNotEmpty()) create("release") {
            storeFile = rootProject.file("keystore/" + signing.getProperty("file"))
            storePassword = signing.getProperty("password")
            keyAlias = signing.getProperty("alias")
            keyPassword = signing.getProperty("password")
        }
    }

    buildTypes {
        debug { applicationIdSuffix = ".debug" }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true; buildConfig = true }
    testOptions { unitTests { isIncludeAndroidResources = true; all { it.maxHeapSize = "2g"; it.systemProperty("robolectric.pixelCopyRenderMode", "hardware") } } }
    packaging { resources.excludes += "/META-INF/{AL2.0,LGPL2.1}" }
}

gradle.taskGraph.whenReady {
    if (allTasks.any { it.project == project && it.name == "assembleRelease" } && (!supabaseUrl.startsWith("https://") || !webUrl.startsWith("https://") || supabaseKey.isBlank())) {
        throw GradleException("Set supabase.url, supabase.key and web.url (https) in android/local.properties before building a release.")
    }
}

dependencies {
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.activity.compose)
    implementation(libs.core.ktx)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.navigation.compose)
    implementation(libs.okhttp)
    implementation(libs.serialization.json)
    implementation(libs.coroutines.android)

    testImplementation(platform(libs.compose.bom))
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.roborazzi)
    testImplementation(libs.roborazzi.compose)
    testImplementation(libs.compose.test.junit4)
    debugImplementation(libs.compose.test.manifest)
}