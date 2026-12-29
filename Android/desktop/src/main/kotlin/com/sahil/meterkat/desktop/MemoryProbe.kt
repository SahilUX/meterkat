package com.sahil.meterkat.desktop

import java.awt.Rectangle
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
        if (Files.exists(close)) {
            closeWindow(window)
            return@withContext
        }
        val content = window.contentPane.locationOnScreen
        val left = content.x + 80
        val y = content.y + 176
        val region = Rectangle(left + 240, y, 80, 96)
        val before = robot.createScreenCapture(region)
        robot.mouseMove(left, y)
        robot.mousePress(InputEvent.BUTTON1_DOWN_MASK)
        try {
            robot.mouseMove(left + 280, y)
            delay(300)
            val during = robot.createScreenCapture(region)
            val changed = (0 until region.width).sumOf { x ->
                (0 until region.height).count { py -> before.getRGB(x, py) != during.getRGB(x, py) }
            }
            check(changed > 100) { "Dragging the usage chart did not redraw the inspection indicator" }
        } finally {
            robot.mouseRelease(InputEvent.BUTTON1_DOWN_MASK)
        }
        val end = System.nanoTime() + 300_000_000_000L
        while (!Files.exists(close) && System.nanoTime() < end) {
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
        closeWindow(window)
    }
}

private fun closeWindow(window: JFrame) {
    SwingUtilities.invokeLater {
        window.dispatchEvent(WindowEvent(window, WindowEvent.WINDOW_CLOSING))
    }
}

private suspend fun awaitMarker(path: Path) {
    while (!Files.exists(path)) delay(50)
}
