package com.madadplus.madad_plus_mobile

import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun popSystemNavigator(): Boolean {
        if (!isTaskRoot) return false
        moveTaskToBack(false)
        // A second Back can arrive while Android is moving the task.
        return true
    }
}
