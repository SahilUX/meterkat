package com.sahil.meterkat.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.sahil.meterkat.data.MeterkatRepository
import com.sahil.meterkat.domain.DemoMode
import com.sahil.meterkat.model.MeterkatState
import com.sahil.meterkat.model.UsagePreferences
import java.time.Instant
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.stateIn

/** Where pairing with a link stands. [error] can say how to remove a device the link left behind. */
/** [reached] is false when the pairing was saved but the computer didn't give usage. */
data class PairingState(
    val busy: Boolean = false,
    val error: String? = null,
    val done: Boolean = false,
    val reached: Boolean = true,
)

/** Keeps repository jobs alive through configuration changes, while polling only in foreground. */
class MeterkatViewModel(val repository: MeterkatRepository) : ViewModel() {
    private val demoMode = DemoMode()

    /** The real state, or the sample data while demo mode is on and no client is paired. */
    val state: StateFlow<MeterkatState> =
        demoMode
            .view(repository.state)
            .stateIn(viewModelScope, SharingStarted.Eagerly, demoMode.overlay(repository.state.value))

    /** True while the sample data is showing. */
    val demo: StateFlow<Boolean> =
        demoMode
            .active(repository.state)
            .stateIn(viewModelScope, SharingStarted.Eagerly, demoMode.isActive(repository.state.value))
    private var foreground: Job? = null
    private val messages = Channel<String>(Channel.BUFFERED)
    val events = messages.receiveAsFlow()

    init {
        perform { repository.initialize() }
        // A paired client ends demo mode for good, also if it was started before the saved ones loaded.
        viewModelScope.launch { repository.state.collect { demoMode.settle(it) } }
    }

    fun enterDemo() = demoMode.enter(repository.state.value, Instant.now())

    fun exitDemo() = demoMode.exit()

    /** Remembers that first-run onboarding is over, so it never comes back. */
    fun completeOnboarding() = perform { repository.completeOnboarding() }

    /** Refreshes the real clients, or rebuilds the sample data around now. */
    fun refresh() {
        if (demo.value) demoMode.refresh(Instant.now()) else perform { repository.refresh() }
    }

    /** Saves display choices. In demo mode they stay in memory and are not saved. */
    fun savePreferences(preferences: UsagePreferences) {
        if (demo.value) demoMode.update(preferences)
        else perform { repository.updatePreferences(preferences) }
    }

    fun foreground(active: Boolean) {
        foreground?.cancel()
        foreground =
            if (active)
                viewModelScope.launch {
                    repository.initialize()
                    while (isActive) {
                        try {
                            demoMode.renewIfStale(Instant.now())
                            if (repository.state.value.clients.isNotEmpty()) repository.refresh()
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            messages.send("Couldn't refresh. Your saved usage is still available.")
                        }
                        delay(60_000)
                    }
                }
            else null
    }

    private val _pairing = MutableStateFlow(PairingState())
    val pairing: StateFlow<PairingState> = _pairing.asStateFlow()

    private val outcomes = Channel<Boolean>(Channel.BUFFERED)
    /** Once per pairing attempt: whether it worked. */
    val pairingOutcomes = outcomes.receiveAsFlow()

    /** Pairs here, not in the screen's scope: a rotation after the code is used would lose the token. */
    fun pair(raw: String, replaceId: String?, ownerFor: String?) {
        if (_pairing.value.busy) return
        _pairing.value = PairingState(busy = true)
        viewModelScope.launch {
            _pairing.value =
                try {
                    val reached = repository.pair(raw, replaceId, ownerFor)
                    outcomes.send(reached)
                    PairingState(done = true, reached = reached)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    outcomes.send(false)
                    PairingState(error = e.message ?: "Could not pair.")
                }
        }
    }

    fun clearPairing() {
        if (!_pairing.value.busy) _pairing.value = PairingState()
    }

    fun perform(block: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                messages.send(e.message ?: "Something went wrong.")
            }
        }
    }

    companion object {
        fun factory(repository: MeterkatRepository) =
            object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T =
                    MeterkatViewModel(repository) as T
            }
    }
}
