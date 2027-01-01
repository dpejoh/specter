package org.matrix.teesim

import java.io.File
import kotlin.system.exitProcess

object Const {
    lateinit var DATA_DIR: String
    val configFile get() = File(DATA_DIR, "config.json")
}

object SystemLogger {
    fun info(message: String) {}
    fun warning(message: String) {}
}

object Scope {
    class Caller(val uid: Int)

    private val uids by lazy {
        File(System.getenv("PACKAGES_LIST")).readLines().associate {
            val (name, uid) = it.split(" ")
            name to uid.toInt()
        }
    }

    fun parse(entry: String): Caller {
        val uid = uids[entry.substringBefore("@")] ?: return Caller(-1)
        return Caller(uid + 100000 * entry.substringAfter("@", "0").toInt())
    }
}

fun main(args: Array<String>) {
    Const.DATA_DIR = args[0]
    try {
        ConfigStore.load()
    } catch (e: ConfigStore.ConfigException) {
        println(e.message)
        exitProcess(1)
    }
}
