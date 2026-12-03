package com.example.qrypta

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    private var passportImageChannelHandler: PassportImageChannelHandler? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        passportImageChannelHandler = PassportImageChannelHandler(
            flutterEngine.dartExecutor.binaryMessenger,
        )
    }

    override fun onDestroy() {
        passportImageChannelHandler?.dispose()
        passportImageChannelHandler = null
        super.onDestroy()
    }
}
