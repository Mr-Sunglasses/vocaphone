package com.vocahq.vocaphone.core

/**
 * Which apps the floating mic may appear in when it is limited to chosen apps
 * (#504). X build only.
 *
 * An allowlist rather than the old blocklist: a newly installed app gets no
 * bubble until the user adds it. Until they first change the list, it is
 * [DEFAULT_MESSAGING] plus the phone's default SMS app, which is where voice
 * input is mostly used. Package names stay on the phone; they are never
 * reported anywhere.
 */
object FloatingMicApps {

    /** Common messaging apps. A package that is not installed costs nothing. */
    val DEFAULT_MESSAGING: Set<String> = setOf(
        "com.whatsapp",
        "com.whatsapp.w4b",
        "org.telegram.messenger",
        "org.telegram.messenger.web",
        "org.thunderdog.challegram",
        "org.thoughtcrime.securesms",
        "com.google.android.apps.messaging",
        "com.samsung.android.messaging",
        "com.android.mms",
        "com.facebook.orca",
        "com.facebook.mlite",
        "com.instagram.android",
        "com.Slack",
        "com.discord",
        "com.viber.voip",
        "jp.naver.line.android",
        "com.tencent.mm",
        "com.snapchat.android",
        "com.google.android.apps.dynamite",
        "com.microsoft.teams",
        "im.vector.app",
        "ch.threema.app",
        "com.kakao.talk",
    )

    /**
     * The list in force. [stored] is null until the user first edits it; the
     * defaults then apply, with the default SMS app (which differs by maker)
     * added when the phone has one.
     */
    fun effective(stored: Set<String>?, defaultSmsPackage: String?): Set<String> =
        stored ?: if (defaultSmsPackage.isNullOrBlank()) {
            DEFAULT_MESSAGING
        } else {
            DEFAULT_MESSAGING + defaultSmsPackage
        }

    /**
     * The apps the bubble really appears in. Exclusions from "every field"
     * mode still apply (they also keep insertion out of an app), so an app
     * that is on both lists is shown unchecked rather than as a checked app
     * whose bubble never comes.
     */
    fun inForce(stored: Set<String>?, defaultSmsPackage: String?, excluded: Set<String>): Set<String> =
        effective(stored, defaultSmsPackage) - excluded

    /** Both lists after the user ticks or unticks [packageName] under "Allowed apps". */
    data class Lists(val allowed: Set<String>, val excluded: Set<String>)

    /**
     * Unticking takes the app off the allowlist. Ticking puts it on and lifts
     * any old exclusion of it: that is the user saying they want the mic there.
     */
    fun toggle(
        stored: Set<String>?,
        defaultSmsPackage: String?,
        excluded: Set<String>,
        packageName: String,
    ): Lists {
        val allowed = effective(stored, defaultSmsPackage)
        return if (packageName in inForce(stored, defaultSmsPackage, excluded)) {
            Lists(allowed - packageName, excluded)
        } else {
            Lists(allowed + packageName, excluded - packageName)
        }
    }
}
