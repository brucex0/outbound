package com.plainstride.outbound.feature.recording

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.plainstride.outbound.core.designsystem.LocalPlainstrideThemeColors

/** A brief tap never pauses; accessibility keeps a direct default action. */
@Composable
internal fun HoldToPauseControl(onPause:()->Unit,compact:Boolean,modifier:Modifier=Modifier) {
    val theme=LocalPlainstrideThemeColors.current
    val pause by rememberUpdatedState(onPause)
    var holding by remember { mutableStateOf(false) }
    val progress by animateFloatAsState(if(holding)1f else 0f,tween(if(holding)900 else 120),label="pause hold")
    val label=stringResource(R.string.recording_hold_to_pause)
    val touch=Modifier.semantics(mergeDescendants=true) {
        contentDescription=label
        role=Role.Button
        onClick { pause();true }
    }.pointerInput(Unit) {
        awaitEachGesture {
            val down=awaitFirstDown()
            holding=true
            try {
                val completed=withTimeoutOrNull(900L) {
                    while(true) {
                        val change=awaitPointerEvent().changes.firstOrNull { it.id==down.id }
                        if(change==null||!change.pressed||change.isConsumed||(change.position-down.position).getDistance()>24.dp.toPx())return@withTimeoutOrNull false
                    }
                    @Suppress("UNREACHABLE_CODE") false
                }?:true
                if(completed)pause()
            } finally { holding=false }
        }
    }
    Surface(modifier.then(touch).then(if(compact)Modifier.size(54.dp) else Modifier.fillMaxWidth().heightIn(min=62.dp)),
        shape=if(compact)CircleShape else RoundedCornerShape(18.dp),color=theme.action,contentColor=theme.actionForeground) {
        Box(contentAlignment=Alignment.Center) {
            if(compact) {
                Column(horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(1.dp)) {
                    Icon(Icons.Default.Pause,null,Modifier.size(20.dp))
                    Text(stringResource(R.string.recording_hold_compact),style=MaterialTheme.typography.labelSmall.copy(fontSize=9.sp,lineHeight=10.sp),fontWeight=FontWeight.Black)
                }
                val ring=theme.actionForeground
                Canvas(Modifier.fillMaxSize().padding(2.dp)) {
                    drawCircle(ring.copy(alpha=.35f),style=Stroke(2.dp.toPx()))
                    drawArc(ring,-90f,360f*progress,false,topLeft=Offset.Zero,style=Stroke(3.dp.toPx(),cap=StrokeCap.Round))
                }
            } else {
                Canvas(Modifier.matchParentSize()) {drawRect(theme.actionForeground.copy(alpha=.18f),size=size.copy(width=size.width*progress))}
                Text(label,Modifier.padding(12.dp),style=MaterialTheme.typography.titleMedium,fontWeight=FontWeight.Bold)
            }
        }
    }
}
