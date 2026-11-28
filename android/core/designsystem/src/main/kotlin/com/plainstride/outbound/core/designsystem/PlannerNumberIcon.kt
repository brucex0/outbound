package com.plainstride.outbound.core.designsystem

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import com.google.android.gms.maps.model.BitmapDescriptor
import com.google.android.gms.maps.model.BitmapDescriptorFactory

/** Numbered comparison markers use the shared semantic route palette and current theme ink/surface. */
internal fun plannerNumberIcon(context: Context, number: Int, routeColor: Int, surface: Int, ink: Int): BitmapDescriptor {
    val scale = context.resources.displayMetrics.density
    val size = (48 * scale).toInt()
    val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    val center = size / 2f
    paint.color = surface
    canvas.drawCircle(center, center, 19 * scale, paint)
    paint.color = routeColor; paint.style = Paint.Style.STROKE; paint.strokeWidth = 3 * scale
    canvas.drawCircle(center, center, 19 * scale, paint)
    paint.color = ink; paint.style = Paint.Style.FILL; paint.textSize = 17 * scale
    paint.typeface = android.graphics.Typeface.DEFAULT_BOLD; paint.textAlign = Paint.Align.CENTER
    canvas.drawText(number.toString(), center, center - (paint.ascent() + paint.descent()) / 2, paint)
    return BitmapDescriptorFactory.fromBitmap(bitmap)
}
