package com.sahil.meterkat.domain

import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.UsagePreferences
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update

/** One run of demo mode: when its sample data was built, and the display choices made meanwhile. */
data class DemoSession(val anchor: Instant, val preferences: UsagePreferences)

/**
 * "Try with sample data". Demo mode is a view over the real state, held in memory only: it stores
 * nothing, schedules nothing and never touches the repository, so leaving it (or the process
 * ending) leaves nothing behind. It applies only while no real client is paired.
 */
class DemoMode {
    private val session = MutableStateFlow<DemoSession?>(null)

    /** Whether the sample data is on, given the real state. */
    fun isActive(real: MeterkatState): Boolean = session.value != null && real.clients.isEmpty()

    /** Starts demo mode. Does nothing while a real client is paired. */
    fun enter(real: MeterkatState, now: Instant) {
        if (real.clients.isEmpty()) session.value = DemoSession(now, real.preferences)
    }

    fun exit() {
        session.value = null
    }

    /** Rebuilds the sample data around [now]: for a manual refresh. */
    fun refresh(now: Instant) {
        session.update { it?.copy(anchor = now) }
    }

    /** Rebuilds the sample data once its earliest reset is near. */
    fun renewIfStale(now: Instant) {
        session.update {
            if (it != null && now.epochSecond - it.anchor.epochSecond >= DemoData.LIFETIME_SECONDS)
                it.copy(anchor = now)
            else it
        }
    }

    /** Display choices made in demo mode stay in memory. */
    fun update(preferences: UsagePreferences) {
        session.update { it?.copy(preferences = preferences) }
    }

    /** [real] unless demo mode is on, then the sample state in its place. */
    fun overlay(real: MeterkatState): MeterkatState =
        session.value?.takeIf { real.clients.isEmpty() }?.let { DemoData.state(it.anchor, it.preferences) }
            ?: real

    fun view(real: Flow<MeterkatState>): Flow<MeterkatState> =
        combine(real, session) { state, _ -> overlay(state) }

    fun active(real: Flow<MeterkatState>): Flow<Boolean> =
        combine(real, session) { state, _ -> isActive(state) }

    /** Drops a session that a real client has outlived, so it can't come back after a removal. */
    fun settle(real: MeterkatState) {
        if (real.clients.isNotEmpty()) exit()
    }
}
