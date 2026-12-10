// Runs CornerFinder on the pictures from render.py and reports how often it
// finds the right corner. See tool/corner_test/run.sh.
import com.uhg0.ar_flutter_plugin_2.CornerFinder
import java.io.File
import kotlin.math.hypot

fun readPgm(f: File): Triple<ByteArray, Int, Int> {
    val b = f.readBytes()
    var i = 0
    val tok = ArrayList<String>()
    while (tok.size < 4) {
        val sb = StringBuilder()
        while (b[i].toInt().toChar().isWhitespace()) i++
        while (!b[i].toInt().toChar().isWhitespace()) sb.append(b[i++].toInt().toChar())
        tok.add(sb.toString())
    }
    i++
    val w = tok[1].toInt()
    val h = tok[2].toInt()
    return Triple(b.copyOfRange(i, i + w * h), w, h)
}

fun main(args: Array<String>) {
    val dir = File(args[0])
    val half = if (args.size > 1) args[1].toInt() else 90
    var cornerOk = 0; var corners = 0; var falseHits = 0; var others = 0; var rugHits = 0; var rugs = 0
    var ms = 0L
    for (line in File(dir, "cases.txt").readLines().filter { it.isNotBlank() }) {
        val p = line.split(" ")
        val (img, w, h) = readPgm(File(dir, p[0]))
        val kind = p[1]
        val t = System.nanoTime()
        val r = CornerFinder.find(img, w, h, w, p[2].toFloat(), p[3].toFloat(), half, p[4].toFloat(), p[5].toFloat(),
            debug = if (System.getenv("DBG") == p[0]) { s: String -> println("  " + s) } else null)
        ms += (System.nanoTime() - t) / 1_000_000
        val err = if (r != null) hypot(r.x - p[6].toFloat(), r.y - p[7].toFloat()) else -1f
        val res = when (kind) {
            "corner" -> { corners++; if (r != null && err < 10) { cornerOk++; "ok" } else if (r == null) "MISS" else "WRONG" }
            "rug" -> { rugs++; if (r != null) { rugHits++; "rug-hit(v=${r.vertical})" } else "ok" }
            else -> { others++; if (r != null) { falseHits++; "FALSE(v=${r.vertical})" } else "ok" }
        }
        println("${p[0]} $kind ${p[8]} -> $res ${r?.let { "(%.0f,%.0f) s=%.2f err=%.1f".format(it.x, it.y, it.score, err) } ?: ""}")
    }
    println("corners found $cornerOk/$corners, false on plain wall $falseHits/$others, rug corners $rugHits/$rugs, avg ${ms / (corners + others + rugs)} ms")
}
