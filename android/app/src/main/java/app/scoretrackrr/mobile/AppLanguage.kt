package app.scoretrackrr.mobile

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import java.util.Locale

// Lint misses the Groovy bundle setting. verifyReleaseBundles checks that the
// base module contains both languages and that Play cannot split them out.
@SuppressLint("AppBundleLocaleChanges")
internal fun Configuration.withLanguage(language: String): Configuration =
    Configuration(this).apply { setLocale(Locale.forLanguageTag(language)) }

internal fun Context.matchResources(language: String): Resources =
    createConfigurationContext(resources.configuration.withLanguage(language)).resources
