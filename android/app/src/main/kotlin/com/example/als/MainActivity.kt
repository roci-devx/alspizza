package com.example.als

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity

// FlutterFragmentActivity is required by flutter_stripe's PaymentSheet.
class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Push notifications arrive on this channel; high importance = sound + pop-up.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel("orders", "Order updates", NotificationManager.IMPORTANCE_HIGH)
            channel.description = "When your order is ready or on its way"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }
}
