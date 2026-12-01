package dev.riccardo.crocuta

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        SubjectLifter.register(applicationContext, messenger)
        NowPlaying.register(applicationContext, messenger)
        AppUpdater.register(this, messenger)
    }

    override fun onDestroy() {
        // Solo quando l'app si chiude davvero, non a ogni rotazione.
        if (isFinishing) NowPlaying.detach()
        super.onDestroy()
    }
}
