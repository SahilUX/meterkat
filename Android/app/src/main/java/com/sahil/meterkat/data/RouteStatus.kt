package com.sahil.meterkat.data

import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.UnknownHostException
import kotlinx.serialization.SerializationException

/** A few words for why one route of a client could not be reached, as the iPhone app words it. */
fun routeFailureMessage(error: Throwable): String =
    when (error) {
        is CompanionHttpError ->
            if (error.code == 401 || error.code == 403) "Token rejected" else "HTTP ${error.code}"
        // Socket timeouts and OkHttp's own call timeout ("timeout") are both interrupted I/O.
        is InterruptedIOException -> "Timed out"
        is UnknownHostException -> "Host not found"
        is ConnectException -> "Connection refused"
        is SerializationException -> "Unexpected response"
        else -> error.message?.takeIf { it.isNotBlank() } ?: "Couldn't connect"
    }
