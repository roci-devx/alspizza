package com.alspizza.als_driver

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Push notifications arrive on this channel; high importance = sound + pop-up.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel("orders", "New deliveries", NotificationManager.IMPORTANCE_HIGH)
            channel.description = "Deliveries added to your queue"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }
}
