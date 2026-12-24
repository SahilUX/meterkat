package com.sahil.meterkat

import com.sahil.meterkat.domain.AlertAccess
import com.sahil.meterkat.domain.AlertSwitchStep
import com.sahil.meterkat.domain.alertSwitchStep
import com.sahil.meterkat.domain.alertSwitchStepAfterAsking
import org.junit.Assert.assertEquals
import org.junit.Test

class AlertAccessTest {
    @Test
    fun `a switch just turns on when Android already allows it`() {
        assertEquals(AlertSwitchStep.TurnOn, alertSwitchStep(AlertAccess.Allowed, canAsk = false))
    }

    @Test
    fun `Android's prompt comes first when the permission is missing`() {
        assertEquals(AlertSwitchStep.Ask, alertSwitchStep(AlertAccess.AppOff, canAsk = true))
    }

    @Test
    fun `settings are offered only when a prompt can't help`() {
        assertEquals(AlertSwitchStep.Explain, alertSwitchStep(AlertAccess.AppOff, canAsk = false))
        assertEquals(AlertSwitchStep.Explain, alertSwitchStep(AlertAccess.ChannelOff, canAsk = false))
    }

    @Test
    fun `allowing in the prompt turns the switch on, unless its channel is off`() {
        assertEquals(AlertSwitchStep.TurnOn, alertSwitchStepAfterAsking(AlertAccess.Allowed, false, false))
        assertEquals(AlertSwitchStep.Explain, alertSwitchStepAfterAsking(AlertAccess.ChannelOff, true, false))
    }

    @Test
    fun `saying no leaves the switch off without an explanation`() {
        // The first and the second "Don't allow".
        assertEquals(AlertSwitchStep.LeaveOff, alertSwitchStepAfterAsking(AlertAccess.AppOff, false, true))
        assertEquals(AlertSwitchStep.LeaveOff, alertSwitchStepAfterAsking(AlertAccess.AppOff, true, false))
    }

    @Test
    fun `a prompt Android didn't show is explained`() {
        assertEquals(AlertSwitchStep.Explain, alertSwitchStepAfterAsking(AlertAccess.AppOff, false, false))
    }
}
