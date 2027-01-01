package android.os

import java.io.File

abstract class FileObserver(dir: File, mask: Int) {
    companion object {
        const val CLOSE_WRITE = 8
        const val MOVED_TO = 128
        const val DELETE = 512
    }

    abstract fun onEvent(event: Int, path: String?)

    fun startWatching() {}
}
