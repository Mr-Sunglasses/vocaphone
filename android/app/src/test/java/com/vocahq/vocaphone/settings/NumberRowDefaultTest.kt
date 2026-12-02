package com.vocahq.vocaphone.settings

import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.preferencesOf
import androidx.datastore.preferences.core.stringPreferencesKey
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class NumberRowDefaultTest {
    private val numberRow = booleanPreferencesKey("keyboard_number_row")
    private val settled = booleanPreferencesKey("keyboard_number_row_default_settled")

    @Test
    fun `a new install starts without the number row`() {
        val next = NumberRowDefault.settle(emptyPreferences())!!
        assertNull(next[numberRow])
        assertFalse(VocaPhoneSettings().numberRowEnabled)
    }

    @Test
    fun `an install from before keeps the number row it had by default`() {
        val before = preferencesOf(stringPreferencesKey("keyboard_height") to "default")
        assertEquals(true, NumberRowDefault.settle(before)!![numberRow])
    }

    @Test
    fun `a choice the user made is kept either way`() {
        assertEquals(false, NumberRowDefault.settle(preferencesOf(numberRow to false))!![numberRow])
        assertEquals(true, NumberRowDefault.settle(preferencesOf(numberRow to true))!![numberRow])
    }

    @Test
    fun `it settles once`() {
        // Turned off after the upgrade: a later launch must not turn it back on.
        assertNull(NumberRowDefault.settle(preferencesOf(settled to true)))
        assertNull(NumberRowDefault.settle(preferencesOf(settled to true, stringPreferencesKey("keyboard_height") to "tall")))
    }
}
