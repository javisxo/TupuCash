package com.tupucash.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/** Aplica el color de acento del usuario (guardado por la app) al botón «+». */
private fun RemoteViews.applyAccent(data: SharedPreferences) {
    val accent = runCatching { Color.parseColor(data.getString("accent", "#5BD6A0")) }.getOrDefault(Color.parseColor("#5BD6A0"))
    val ink = runCatching { Color.parseColor(data.getString("accentInk", "#04281B")) }.getOrDefault(Color.parseColor("#04281B"))
    if (Build.VERSION.SDK_INT >= 31) {
        setColorStateList(R.id.add, "setBackgroundTintList", ColorStateList.valueOf(accent))
        setColorStateList(R.id.add, "setImageTintList", ColorStateList.valueOf(ink))
    } else {
        setInt(R.id.add, "setColorFilter", ink)
    }
}

private fun quickUri(category: String? = null): Uri =
    if (category == null) Uri.parse("tupucash://quick") else Uri.parse("tupucash://quick?cat=$category")

/** Widget 1×1: un «+» que abre la entrada rápida. */
class QuickAddWidget : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_quick_add).apply {
                applyAccent(widgetData)
                setOnClickPendingIntent(R.id.root, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, quickUri()))
            }
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}

/** Widget 4×1: «+» y las 3 categorías más usadas; tocar una abre directamente el teclado de importe. */
class FavoritesWidget : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        val chips = intArrayOf(R.id.fav0, R.id.fav1, R.id.fav2)
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_favorites).apply {
                applyAccent(widgetData)
                setOnClickPendingIntent(R.id.add, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, quickUri()))
                chips.forEachIndexed { i, chip ->
                    val name = widgetData.getString("fav${i}_name", null)
                    val cat = widgetData.getString("fav${i}_id", null)
                    if (name == null || cat == null) {
                        setViewVisibility(chip, View.INVISIBLE)
                    } else {
                        setViewVisibility(chip, View.VISIBLE)
                        setTextViewText(chip, name)
                        setOnClickPendingIntent(chip, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, quickUri(cat)))
                    }
                }
            }
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
