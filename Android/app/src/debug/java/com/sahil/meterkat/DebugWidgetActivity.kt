package com.sahil.meterkat

class DebugWidgetActivity : com.sahil.meterkat.widget.WidgetConfigurationActivity() {
    override val previewOnly = true
    internal override val previewKind get() = com.sahil.meterkat.widget.WidgetKind.entries.firstOrNull {
        it.name.equals(intent.getStringExtra("meterkat_debug_widget"), ignoreCase = true)
    } ?: com.sahil.meterkat.widget.WidgetKind.ALL
    override fun previewState() = com.sahil.meterkat.domain.DemoData.state(java.time.Instant.now(), com.sahil.meterkat.model.UsagePreferences(graphs = true))
}
