package com.sahil.meterkat.desktop

import java.awt.Robot
import java.awt.event.InputEvent
import java.awt.event.WindowEvent
import java.nio.file.Files
import java.nio.file.Path
import javax.swing.JFrame
import javax.swing.SwingUtilities
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

internal suspend fun runMemoryProbe(window: JFrame) {
    val directory = System.getenv("METERKAT_DESKTOP_PROBE_DIR")?.let(Path::of) ?: return
    withContext(Dispatchers.IO) {
        val ready = directory.resolve("ui.pid")
        val robot = Robot()
        robot.waitForIdle()
        Files.writeString(ready, ProcessHandle.current().pid().toString())
        val interact = directory.resolve("interact")
        val close = directory.resolve("close")
        while (!Files.exists(interact) && !Files.exists(close)) delay(50)
        val chart = window.contentPane.locationOnScreen
        val end = System.nanoTime() + 300_000_000_000L
        while (!Files.exists(close) && System.nanoTime() < end) {
            val left = chart.x + 80
            val y = chart.y + 176
            robot.mouseMove(left, y)
            robot.mousePress(InputEvent.BUTTON1_DOWN_MASK)
            try {
                repeat(25) { step ->
                    robot.mouseMove(left + step * 16, y)
                    delay(20)
                }
            } finally {
                robot.mouseRelease(InputEvent.BUTTON1_DOWN_MASK)
            }
            delay(300)
        }
        Files.writeString(directory.resolve("used"), "")
        awaitMarker(close)
        SwingUtilities.invokeLater {
            window.dispatchEvent(WindowEvent(window, WindowEvent.WINDOW_CLOSING))
        }
    }
}

private suspend fun awaitMarker(path: Path) {
    while (!Files.exists(path)) delay(50)
}
