package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.settings.BubbleBehavior
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FloatingMicAppsTest {

    @Test
    fun `until edited the list is the messaging defaults plus the default sms app`() {
        val effective = FloatingMicApps.effective(stored = null, defaultSmsPackage = "com.maker.sms")
        assertTrue("com.whatsapp" in effective)
        assertTrue("org.thoughtcrime.securesms" in effective)
        assertTrue("com.maker.sms" in effective)
        assertEquals(FloatingMicApps.DEFAULT_MESSAGING, FloatingMicApps.effective(null, null))
    }

    @Test
    fun `an edited list is the user's alone, even when empty`() {
        assertEquals(setOf("com.example.chat"), FloatingMicApps.effective(setOf("com.example.chat"), "com.maker.sms"))
        assertEquals(emptySet<String>(), FloatingMicApps.effective(emptySet(), "com.maker.sms"))
    }

    @Test
    fun `the first toggle keeps the defaults and changes only the tapped app`() {
        val removed = FloatingMicApps.toggle(
            stored = null, defaultSmsPackage = "com.maker.sms", excluded = emptySet(), packageName = "com.whatsapp",
        ).allowed
        assertFalse("com.whatsapp" in removed)
        assertTrue("com.maker.sms" in removed)
        assertTrue("org.telegram.messenger" in removed)

        val added = FloatingMicApps.toggle(
            stored = removed, defaultSmsPackage = null, excluded = emptySet(), packageName = "com.example.notes",
        ).allowed
        assertTrue("com.example.notes" in added)
        assertFalse("com.whatsapp" in added)
    }

    @Test
    fun `an app excluded in every-field mode is shown unticked and ticking it lifts the exclusion`() {
        val excluded = setOf("com.whatsapp", "com.example.bank")
        // Allowed by default, but excluded: the bubble would never come, so it is not ticked.
        assertFalse("com.whatsapp" in FloatingMicApps.inForce(null, null, excluded))

        val ticked = FloatingMicApps.toggle(null, null, excluded, "com.whatsapp")
        assertTrue("com.whatsapp" in ticked.allowed)
        assertEquals(setOf("com.example.bank"), ticked.excluded)
        assertTrue("com.whatsapp" in FloatingMicApps.inForce(ticked.allowed, null, ticked.excluded))

        // Unticking never adds an exclusion: insertion rules stay what the user set.
        val unticked = FloatingMicApps.toggle(ticked.allowed, null, ticked.excluded, "com.whatsapp")
        assertFalse("com.whatsapp" in unticked.allowed)
        assertEquals(setOf("com.example.bank"), unticked.excluded)
    }

    @Test
    fun `nothing stored means the allowlist for new users and every field for earlier ones`() {
        assertEquals(BubbleBehavior.ALLOWED_APPS, BubbleBehavior.fromStored(null, disclosureAccepted = false))
        // Accepted the disclosure before the allowlist existed: the bubble
        // keeps appearing where it did.
        assertEquals(BubbleBehavior.EVERY_EDITABLE_FIELD, BubbleBehavior.fromStored(null, disclosureAccepted = true))
        // A stored choice always wins.
        assertEquals(BubbleBehavior.ALLOWED_APPS, BubbleBehavior.fromStored("ALLOWED_APPS", disclosureAccepted = true))
        assertEquals(BubbleBehavior.OFF, BubbleBehavior.fromStored("OFF", disclosureAccepted = false))
        assertEquals(BubbleBehavior.ALLOWED_APPS, BubbleBehavior.fromStored("SOMETHING_OLD", disclosureAccepted = false))
    }
}
