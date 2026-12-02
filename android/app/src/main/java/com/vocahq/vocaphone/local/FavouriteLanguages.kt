package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.TranscriptionLanguage
import java.util.Locale

/** One language the keyboard can switch to, with the model that hears it. */
data class FavouriteLanguage(val language: String, val modelId: String)

/**
 * The keyboard's language switch: two or three dictation languages, each
 * paired with a downloaded model, one tap apart (#422, #145).
 *
 * A language alone is not enough to switch on. Parakeet does not hear Hindi
 * and IndicConformer does not hear English, so each favourite names the model
 * that will transcribe it, and switching changes both together.
 *
 * Hidden until there are [MIN_SHOWN] favourites with on-device transcription
 * on: one favourite has nothing to switch to, and a gateway picks its own
 * model. Mirrors `FavouriteLanguages` on iOS.
 */
object FavouriteLanguages {
    const val MAX = 3
    const val MIN_SHOWN = 2

    /** What one tap on the switch does. */
    sealed interface Step {
        val favourite: FavouriteLanguage

        /** The model is on the phone: change language and model together. */
        data class Use(override val favourite: FavouriteLanguage) : Step

        /** The model is not on the phone: open the download instead of switching. */
        data class Download(override val favourite: FavouriteLanguage) : Step
    }

    /**
     * Stored as `en:model-id,hi:model-id`. Unreadable or repeated entries are
     * dropped rather than failing the list, Automatic is not a favourite (it
     * names no language to switch to), and anything past [MAX] is ignored.
     */
    fun decode(stored: String?): List<FavouriteLanguage> {
        if (stored.isNullOrBlank()) return emptyList()
        val seen = mutableSetOf<String>()
        return stored.split(',')
            .mapNotNull { entry ->
                val language = entry.substringBefore(':', "").trim().lowercase(Locale.ROOT)
                val model = entry.substringAfter(':', "").trim()
                if (language.isEmpty() || language == AUTOMATIC || model.isEmpty()) return@mapNotNull null
                FavouriteLanguage(language, model).takeIf { seen.add(language) }
            }
            .take(MAX)
    }

    fun encode(favourites: List<FavouriteLanguage>): String =
        favourites.take(MAX).joinToString(",") { "${it.language}:${it.modelId}" }

    /** Whether the keyboard shows the switch at all. */
    fun isShown(favourites: List<FavouriteLanguage>, onDevice: Boolean): Boolean =
        onDevice && favourites.size >= MIN_SHOWN

    /** The favourite in force now, or -1 when the settings match none of them. */
    fun currentIndex(favourites: List<FavouriteLanguage>, language: String, modelId: String): Int =
        favourites.indexOfFirst { it.language == language && it.modelId == modelId }

    /**
     * The next favourite after the one in force, wrapping round; the first one
     * when the settings match none. Null when there is nothing to switch to.
     */
    fun next(
        favourites: List<FavouriteLanguage>,
        language: String,
        modelId: String,
        downloaded: Set<String>,
    ): Step? {
        if (favourites.size < MIN_SHOWN) return null
        val target = favourites[(currentIndex(favourites, language, modelId) + 1) % favourites.size]
        val ready = target.modelId in downloaded && LocalModelCatalog.find(target.modelId) != null
        return if (ready) Step.Use(target) else Step.Download(target)
    }

    /** What the switch shows: the language code, as on a globe key ("EN", "HI"). */
    fun label(language: String): String = language.uppercase(Locale.ROOT)

    /**
     * The downloaded models that hear [language], in the order the settings
     * offer them: setup's own rows first ([ranking], best first), then the
     * rest by accuracy. Only downloaded models: a favourite is for switching
     * now, not for browsing the catalog.
     */
    fun modelsFor(language: String, downloaded: Set<String>, ranking: List<String>): List<LocalModelDescriptor> =
        LocalModelCatalog.all
            .filter { it.id in downloaded && it.coversLanguage(language) }
            .sortedWith(
                compareBy<LocalModelDescriptor> { model ->
                    ranking.indexOf(model.id).takeIf { it >= 0 } ?: Int.MAX_VALUE
                }
                    .thenByDescending { it.plain.accuracy }
                    .thenBy { it.id },
            )

    /**
     * The model a newly added favourite starts with: the best downloaded one
     * that hears it, or, when none does, setup's best choice, which the
     * settings then offer to download.
     */
    fun defaultModel(language: String, downloaded: Set<String>, ranking: List<String>): String? =
        modelsFor(language, downloaded, ranking).firstOrNull()?.id ?: ranking.firstOrNull()

    /**
     * The language codes a favourite can be added for: those with a model
     * already downloaded that hears them, or a model setup would offer this
     * phone. A language with neither could only be added with no model.
     */
    fun addableLanguages(profile: DeviceProfile, downloaded: Set<String>): Set<String> =
        TranscriptionLanguage.entries
            .map { it.wireValue }
            .filter { it != AUTOMATIC }
            .filterTo(mutableSetOf()) { defaultModel(it, downloaded, ranking(profile, it)) != null }

    /** Setup's rows for [language], best first: the ranking [modelsFor] follows. */
    fun ranking(profile: DeviceProfile, language: String): List<String> =
        ModelChoices.choices(profile, language).map { it.model.id }

    /**
     * Adds [favourite], or changes the model of the language already there.
     * A fourth language is refused: the list is unchanged.
     */
    fun put(favourites: List<FavouriteLanguage>, favourite: FavouriteLanguage): List<FavouriteLanguage> {
        val index = favourites.indexOfFirst { it.language == favourite.language }
        return when {
            index >= 0 -> favourites.toMutableList().also { it[index] = favourite }
            favourites.size >= MAX -> favourites
            else -> favourites + favourite
        }
    }

    fun remove(favourites: List<FavouriteLanguage>, language: String): List<FavouriteLanguage> =
        favourites.filterNot { it.language == language }

    private const val AUTOMATIC = "auto"
}
