package app.scoretrackrr.mobile

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import androidx.test.runner.AndroidJUnitRunner
import java.io.File
import java.nio.file.Files

// Keep the real activity, the bundled engine and disk writes. Never open the installed library.
class ScoretrackrrTestRunner : AndroidJUnitRunner() {
    override fun newApplication(cl: ClassLoader, className: String, context: Context): Application =
        super.newApplication(cl, TestApplication::class.java.name, context)
}

class TestApplication : Application() {
    private val sandbox by lazy { Files.createTempDirectory(cacheDir.toPath(), "ui-test-").toFile() }
    private val preferences = mutableSetOf<String>()

    override fun getFilesDir(): File = sandbox

    override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
        val key = "${sandbox.name}-$name"
        preferences.add(key)
        return super.getSharedPreferences(key, mode)
    }

    fun clearTestLibrary() {
        sandbox.listFiles()?.forEach { check(it.deleteRecursively()) }
        preferences.forEach { deleteSharedPreferences(it) }
        preferences.clear()
    }
}
