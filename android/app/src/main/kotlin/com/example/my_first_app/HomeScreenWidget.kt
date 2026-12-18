package com.example.my_first_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews

/**
 * One of the app's widgets, on the Android home screen.
 *
 * The launcher inflates and draws this in its own process from RemoteViews,
 * which is why it cannot simply mirror a card from the dashboard: there is
 * no Flutter engine out here, and no surface for a camera, a video or a 3D
 * scene. What it can do is read a few plain strings and draw them, so the
 * Dart side reduces the chosen widget to a headline and writes it where
 * this can find it.
 *
 * Reading shared preferences directly, rather than being handed a rendered
 * picture, is the point: the home screen keeps showing the last known
 * numbers with the app asleep or killed, which is exactly when someone is
 * looking at it.
 */
class HomeScreenWidget : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        manager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) {
            render(context, manager, id)
        }
    }

    companion object {
        /** Flutter's shared_preferences plugin namespaces every key. */
        private const val PREFS = "FlutterSharedPreferences"
        private const val PREFIX = "flutter."

        /** Redraws every placed instance. Called when Dart has new numbers. */
        fun refreshAll(context: Context) {
            try {
                val manager = AppWidgetManager.getInstance(context) ?: return
                val ids = manager.getAppWidgetIds(
                    ComponentName(context, HomeScreenWidget::class.java),
                )
                for (id in ids) render(context, manager, id)
            } catch (e: Exception) {
                // A launcher that will not talk to us is not worth a crash.
            }
        }

        private fun render(
            context: Context,
            manager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val views = RemoteViews(context.packageName, R.layout.widget_exitzero)

            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            // Everything crosses as a string on purpose: shared_preferences
            // has encoded numbers differently across versions, and asking
            // for the wrong type here would throw inside the launcher.
            val title = read(prefs, "exitzero_home_title")
            val value = read(prefs, "exitzero_home_value")
            val caption = read(prefs, "exitzero_home_caption")
            val progress = read(prefs, "exitzero_home_progress")
            val accent = read(prefs, "exitzero_home_accent")

            val chosen = read(prefs, "exitzero_home_widget_id")
            if (chosen.isEmpty() || value.isEmpty()) {
                // Nothing picked yet, or nothing to show. Say so rather than
                // leaving an empty rectangle the person cannot interpret.
                views.setTextViewText(R.id.widget_title, "EXITZERO")
                views.setTextViewText(R.id.widget_value, "—")
                views.setTextViewText(
                    R.id.widget_caption,
                    "Open the app and pick a widget for the home screen.",
                )
                views.setViewVisibility(R.id.widget_progress, View.GONE)
            } else {
                views.setTextViewText(R.id.widget_title, title.uppercase())
                views.setTextViewText(R.id.widget_value, value)
                views.setTextViewText(R.id.widget_caption, caption)
                views.setViewVisibility(
                    R.id.widget_title,
                    if (title.isEmpty()) View.GONE else View.VISIBLE,
                )
                views.setViewVisibility(
                    R.id.widget_caption,
                    if (caption.isEmpty()) View.GONE else View.VISIBLE,
                )

                val tint = parseColour(accent)
                if (tint != null) views.setTextColor(R.id.widget_value, tint)

                val fraction = progress.toFloatOrNull()
                if (fraction == null) {
                    views.setViewVisibility(R.id.widget_progress, View.GONE)
                } else {
                    views.setViewVisibility(R.id.widget_progress, View.VISIBLE)
                    // The bar's max is 1000, so a 0..1 fraction keeps a
                    // usable amount of precision as an integer.
                    val clamped = fraction.coerceIn(0f, 1f)
                    views.setProgressBar(
                        R.id.widget_progress,
                        1000,
                        (clamped * 1000).toInt(),
                        false,
                    )
                }
            }

            views.setOnClickPendingIntent(R.id.widget_root, openApp(context))

            try {
                manager.updateAppWidget(appWidgetId, views)
            } catch (e: Exception) {
                // Nothing useful to do; the next update will try again.
            }
        }

        private fun read(
            prefs: android.content.SharedPreferences,
            key: String,
        ): String {
            return try {
                prefs.getString(PREFIX + key, "") ?: ""
            } catch (e: Exception) {
                // Written as another type by an older build of the app.
                ""
            }
        }

        private fun parseColour(raw: String): Int? {
            if (raw.isEmpty()) return null
            return try {
                Color.parseColor(raw)
            } catch (e: Exception) {
                null
            }
        }

        /** Tapping the widget opens the dashboard. */
        private fun openApp(context: Context): PendingIntent {
            val intent = context.packageManager
                .getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return PendingIntent.getActivity(
                context,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}
