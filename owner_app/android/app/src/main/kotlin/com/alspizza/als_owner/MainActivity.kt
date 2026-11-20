package com.alspizza.als_owner

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity

// Shares plugins with the customer app (incl. flutter_stripe), which needs a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Push notifications arrive on this channel; high importance = sound + pop-up.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel("orders", "New orders & alerts", NotificationManager.IMPORTANCE_HIGH)
            channel.description = "New orders and store alerts"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }
}
