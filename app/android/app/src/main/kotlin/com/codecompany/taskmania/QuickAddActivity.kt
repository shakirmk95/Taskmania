package com.codecompany.taskmania

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs

/**
 * Translucent quick-add window launched from the Quick Add home-screen widget.
 * Runs the Dart entry point `quickAddMain` (lib/main.dart) in its own engine so it opens fast
 * without the full app UI.
 */
class QuickAddActivity : FlutterActivity() {
    override fun getDartEntrypointFunctionName(): String = "quickAddMain"

    override fun getDartEntrypointArgs(): List<String> =
        if (intent?.getBooleanExtra(EXTRA_VOICE, false) == true) listOf("voice") else emptyList()

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        FlutterActivityLaunchConfigs.BackgroundMode.transparent

    companion object {
        const val EXTRA_VOICE = "voice"
    }
}
