package com.vocahq.vocaphone.dictation

import com.vocahq.vocaphone.local.LocalModelCatalog
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** A shared file takes the user's dictation route, once that route can run. */
class SharedAudioRouteTest {
    private val model = LocalModelCatalog.all.first().id

    @Test
    fun `an installed model is used even before the launch refresh has listed it`() {
        // The downloaded set starts empty on a cold launch; the stat check is
        // what answers, and a share must not ask for a download it has.
        val route = SharedAudioTranscriber.route(
            VocaPhoneSettings(localTranscriptionEnabled = true, localModelId = model),
            token = null,
            modelFilesPresent = { it == model },
        )
        assertEquals(SharedAudioRoute.OnDevice(model), route)
    }

    @Test
    fun `a model whose files are missing asks for the download`() {
        val route = SharedAudioTranscriber.route(
            VocaPhoneSettings(localTranscriptionEnabled = true, localModelId = model),
            token = null,
            modelFilesPresent = { false },
        )
        assertTrue(route is SharedAudioRoute.Unavailable)
    }

    @Test
    fun `a retired or unknown model id is not treated as installed`() {
        val route = SharedAudioTranscriber.route(
            VocaPhoneSettings(localTranscriptionEnabled = true, localModelId = "retired-model"),
            token = null,
            modelFilesPresent = { true },
        )
        assertTrue(route is SharedAudioRoute.Unavailable)
    }

    @Test
    fun `the gateway is used only when it is the route and is configured`() {
        val gateway = VocaPhoneSettings(
            localTranscriptionEnabled = false,
            gatewayUrl = "http://192.0.2.1:8765",
            hasToken = true,
        )
        assertEquals(SharedAudioRoute.Gateway, SharedAudioTranscriber.route(gateway, "token", { true }))
        assertTrue(SharedAudioTranscriber.route(gateway, null, { true }) is SharedAudioRoute.Unavailable)
        assertTrue(
            SharedAudioTranscriber.route(gateway.copy(gatewayUrl = ""), "token", { true })
                is SharedAudioRoute.Unavailable,
        )
    }

    @Test
    fun `an on-device route never falls back to the gateway`() {
        val both = VocaPhoneSettings(
            localTranscriptionEnabled = true,
            localModelId = model,
            gatewayUrl = "http://192.0.2.1:8765",
            hasToken = true,
        )
        assertTrue(SharedAudioTranscriber.route(both, "token", { false }) is SharedAudioRoute.Unavailable)
    }
}
