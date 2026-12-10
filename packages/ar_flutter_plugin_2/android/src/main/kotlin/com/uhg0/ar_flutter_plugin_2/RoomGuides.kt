package com.uhg0.ar_flutter_plugin_2

import android.opengl.Matrix
import android.util.Log
import com.google.ar.core.Camera
import com.google.ar.core.Config
import com.google.ar.core.Coordinates2d
import com.google.ar.core.Frame
import com.google.ar.core.Plane
import com.google.ar.core.Pose
import com.google.ar.core.TrackingState
import io.flutter.FlutterInjector
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.acos
import com.google.android.filament.MaterialInstance
import dev.romainguy.kotlin.math.Float3
import dev.romainguy.kotlin.math.Float4
import dev.romainguy.kotlin.math.Quaternion
import dev.romainguy.kotlin.math.cross
import dev.romainguy.kotlin.math.dot
import dev.romainguy.kotlin.math.length
import dev.romainguy.kotlin.math.normalize
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.sceneview.ar.ARSceneView
import io.github.sceneview.node.CubeNode
import io.github.sceneview.node.CylinderNode
import io.github.sceneview.node.Node
import io.github.sceneview.node.SphereNode
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

/**
 * RoomScan additions: measurement guides drawn in the AR scene (corner dots,
 * lines, translucent wall surfaces, openings), a centre aim reticle with a
 * live "rubber band" line, brightness monitoring and torch control.
 */
class RoomGuides(
    private val sceneView: ARSceneView,
    private val channel: MethodChannel,
) {
    private val TAG = "RoomGuides"
    private val guideNodes = mutableListOf<Node>()
    private var reticle: CylinderNode? = null
    private var reticleW: CylinderNode? = null
    private var rubber: CylinderNode? = null
    private var lastPoint: Float3? = null
    private var rubberEnabled = true
    private var aimEnabled = false
    private var lastAimSent = 0L
    private var lastBrightnessAt = 0L
    private var brightness = -1.0

    // ---- door / window detection state ----
    private var detector: DoorWindowDetector? = null
    private var detectEnabled = false
    private var detectLoading = false
    @Volatile private var detectBusy = false
    @Volatile private var destroyed = false
    private var lastDetectAt = 0L
    private var detThreshold = 0.35f
    private class Pending(
        val dets: List<DoorWindowDetector.Det>, val rotation: Int,
        val imgW: Int, val imgH: Int, val pose: Pose,
    )
    @Volatile private var pending: Pending? = null
    private val bgScope = CoroutineScope(Dispatchers.Default)
    private val mainScope = CoroutineScope(Dispatchers.Main)

    // ---- corner hints (two walls meeting the floor) ----
    private val hintNodes = mutableListOf<SphereNode>()
    private var hints: List<Float3> = emptyList()
    private var lastHintsAt = 0L
    private var knownFloorY: Float? = null
    private var guidePts: List<Float3> = emptyList()
    private var planeFloorY: Float? = null

    // ---- corners found in the camera picture (CornerFinder) ----
    @Volatile private var cvBusy = false
    private var lastCvAt = 0L
    private var guidesClosed = false
    private var cvEnabled = true
    private class CvPending(val x: Float, val y: Float, val pose: Pose, val floorY: Float)
    @Volatile private var cvPending: CvPending? = null
    private var cvHint: Float3? = null
    private var cvHintAt = 0L

    private val engine get() = sceneView.engine
    private val mats = mutableMapOf<String, MaterialInstance>()

    private fun mat(key: String, c: Float4): MaterialInstance =
        mats.getOrPut(key) { sceneView.materialLoader.createColorInstance(c) }

    private val pointGood get() = mat("pointGood", Float4(0.1f, 0.9f, 0.3f, 1f))
    private val pointWeak get() = mat("pointWeak", Float4(1f, 0.6f, 0.05f, 1f))
    private val pointBad get() = mat("pointBad", Float4(1f, 0.15f, 0.15f, 1f))
    private val pointSel get() = mat("pointSel", Float4(0.3f, 0.5f, 1f, 1f))
    private val stairMat get() = mat("stair", Float4(0.75f, 0.45f, 1f, 1f))
    private val lineMat get() = mat("line", Float4(1f, 1f, 1f, 1f))
    private val wallMat get() = mat("wall", Float4(0.1f, 0.7f, 1f, 0.28f))
    private val edgeMat get() = mat("edge", Float4(0.1f, 0.8f, 1f, 1f))
    private val openingMat get() = mat("opening", Float4(1f, 0.85f, 0.1f, 1f))
    private val reticleOk get() = mat("retOk", Float4(0.2f, 1f, 0.4f, 0.75f))
    private val reticleWeak get() = mat("retWeak", Float4(1f, 0.6f, 0.1f, 0.75f))
    private val rubberMat get() = mat("rubber", Float4(1f, 0.9f, 0.2f, 1f))
    private val hintMat get() = mat("hint", Float4(0.15f, 1f, 0.35f, 0.65f))
    private val doneLineMat get() = mat("doneLine", Float4(0.2f, 0.85f, 0.45f, 1f))
    private val doneWallMat get() = mat("doneWall", Float4(0.2f, 0.85f, 0.45f, 0.16f))

    // ---------- geometry helpers ----------

    /** Rotation taking the +Y axis to [dir]. */
    private fun quatFromUp(dir: Float3): Quaternion {
        val d = normalize(dir)
        val up = Float3(0f, 1f, 0f)
        val dt = dot(up, d)
        if (dt < -0.9999f) return Quaternion(1f, 0f, 0f, 0f)
        val c = cross(up, d)
        return normalize(Quaternion(c.x, c.y, c.z, 1f + dt))
    }

    private fun placeSegment(n: Node, a: Float3, b: Float3) {
        val d = b - a
        val len = length(d)
        n.position = (a + b) * 0.5f
        n.quaternion = quatFromUp(if (len < 1e-5f) Float3(0f, 1f, 0f) else d)
        n.scale = Float3(1f, max(len, 0.001f), 1f)
    }

    private fun segment(a: Float3, b: Float3, radius: Float, m: MaterialInstance): Node {
        val n = CylinderNode(engine = engine, radius = radius, height = 1f, materialInstance = m)
        placeSegment(n, a, b)
        return n
    }

    private fun add(n: Node) {
        sceneView.addChildNode(n)
        guideNodes.add(n)
    }

    @Suppress("UNCHECKED_CAST")
    private fun f3(o: Any?): Float3 {
        val l = o as List<Number>
        return Float3(l[0].toFloat(), l[1].toFloat(), l[2].toFloat())
    }

    // ---------- method calls ----------

    @Suppress("UNCHECKED_CAST")
    fun handleSetGuides(call: MethodCall, result: MethodChannel.Result) {
        try {
            guideNodes.forEach {
                sceneView.removeChildNode(it)
                it.destroy()
            }
            guideNodes.clear()

            val pts = (call.argument<List<Any>>("points") ?: emptyList()).map { f3(it) }
            val closed = call.argument<Boolean>("closed") ?: false
            val h = (call.argument<Number>("wallHeight") ?: 0).toFloat()
            val floorY = (call.argument<Number>("floorY") ?: 0).toFloat()
            rubberEnabled = call.argument<Boolean>("rubberBand") ?: true
            val openings = call.argument<List<Map<String, Any>>>("openings") ?: emptyList()
            val levels = call.argument<List<Number>>("levels") ?: emptyList()
            val selected = call.argument<Number>("selected")?.toInt() ?: -1
            val extra = (call.argument<List<Any>>("extraPoints") ?: emptyList()).map { f3(it) }
            val extraLines = call.argument<Boolean>("extraLines") ?: false
            val others = call.argument<List<Map<String, Any>>>("others") ?: emptyList()
            cvEnabled = call.argument<Boolean>("cornerFinder") ?: true
            if (!cvEnabled) cvHint = null

            // Rooms already finished in this scan stay visible (green).
            for (o in others) {
                val op = ((o["points"] as? List<Any>) ?: emptyList()).map { f3(it) }
                    .map { Float3(it.x, floorY, it.z) }
                val oh = ((o["height"] as? Number) ?: 0).toFloat()
                for (i in op.indices) {
                    val a = op[i]
                    val b = op[(i + 1) % op.size]
                    add(segment(a, b, 0.006f, doneLineMat))
                    if (oh > 0.05f) {
                        val d = b - a
                        val len = length(d)
                        if (len > 0.02f) {
                            val theta = atan2(-d.z, d.x)
                            add(CubeNode(engine = engine, size = Float3(len, oh, 0.004f), materialInstance = doneWallMat).apply {
                                position = (a + b) * 0.5f + Float3(0f, oh / 2f, 0f)
                                quaternion = Quaternion(0f, sin(theta / 2f), 0f, cos(theta / 2f))
                            })
                        }
                        val up = Float3(0f, oh, 0f)
                        add(segment(a + up, b + up, 0.004f, doneLineMat))
                    }
                }
            }

            // Snap everything to the floor level for a clean outline.
            val floor = pts.map { Float3(it.x, floorY, it.z) }
            floor.forEachIndexed { i, p ->
                val m = when {
                    i == selected -> pointSel
                    i < levels.size && levels[i].toInt() == 2 -> pointBad
                    i < levels.size && levels[i].toInt() == 1 -> pointWeak
                    else -> pointGood
                }
                add(SphereNode(engine = engine, radius = if (i == selected) 0.04f else 0.028f, materialInstance = m).apply {
                    position = p
                })
            }
            // Stair points (purple), joined in order when extraLines is set.
            extra.forEachIndexed { i, p ->
                add(SphereNode(engine = engine, radius = 0.022f, materialInstance = stairMat).apply { position = p })
                if (extraLines && i > 0) add(segment(extra[i - 1], p, 0.005f, stairMat))
            }
            val edges = if (closed) floor.size else floor.size - 1
            for (i in 0 until edges) {
                val a = floor[i]
                val b = floor[(i + 1) % floor.size]
                add(segment(a, b, 0.006f, lineMat))

                if (h > 0.05f) {
                    // Expected wall surface: translucent panel + wireframe.
                    val d = b - a
                    val len = length(d)
                    if (len > 0.02f) {
                        val theta = atan2(-d.z, d.x)
                        add(CubeNode(engine = engine, size = Float3(len, h, 0.004f), materialInstance = wallMat).apply {
                            position = (a + b) * 0.5f + Float3(0f, h / 2f, 0f)
                            quaternion = Quaternion(0f, sin(theta / 2f), 0f, cos(theta / 2f))
                        })
                    }
                    val up = Float3(0f, h, 0f)
                    add(segment(a + up, b + up, 0.005f, edgeMat))
                    add(segment(a, a + up, 0.005f, edgeMat))
                }
            }
            if (h > 0.05f && !closed && floor.isNotEmpty()) {
                val last = floor.last()
                add(segment(last, last + Float3(0f, h, 0f), 0.005f, edgeMat))
            }

            openings.forEach { o ->
                val a = f3(o["a"])
                val b = f3(o["b"])
                val bottom = (o["bottom"] as Number).toFloat() + floorY
                val top = (o["top"] as Number).toFloat() + floorY
                val p1 = Float3(a.x, bottom, a.z)
                val p2 = Float3(b.x, bottom, b.z)
                val p3 = Float3(b.x, top, b.z)
                val p4 = Float3(a.x, top, a.z)
                add(segment(p1, p2, 0.007f, openingMat))
                add(segment(p2, p3, 0.007f, openingMat))
                add(segment(p3, p4, 0.007f, openingMat))
                add(segment(p4, p1, 0.007f, openingMat))
            }

            guidePts = floor
            guidesClosed = closed
            if (floor.isNotEmpty()) knownFloorY = floorY
            lastPoint = floor.lastOrNull()
            if (closed) lastPoint = null
            result.success(null)
        } catch (e: Exception) {
            Log.e(TAG, "setGuides", e)
            result.error("GUIDES_ERROR", e.message, null)
        }
    }

    fun handleSetAimEnabled(call: MethodCall, result: MethodChannel.Result) {
        aimEnabled = call.argument<Boolean>("enabled") ?: false
        if (!aimEnabled) {
            hintNodes.forEach { it.isVisible = false }
            hideReticles()
            rubber?.isVisible = false
        }
        result.success(null)
    }

    fun handleSetTorch(call: MethodCall, result: MethodChannel.Result) {
        val on = call.argument<Boolean>("on") ?: false
        val session = sceneView.session
        if (session == null) {
            result.success(false)
            return
        }
        try {
            val config = session.config
            config.flashMode = if (on) Config.FlashMode.TORCH else Config.FlashMode.OFF
            session.configure(config)
            result.success(true)
        } catch (e: Exception) {
            Log.e(TAG, "torch", e)
            result.success(false)
        }
    }

    // ---------- per frame ----------

    fun onFrame(frame: Frame) {
        if (destroyed) return
        if (!aimEnabled) return
        val now = System.currentTimeMillis()

        if (now - lastBrightnessAt > 700) {
            lastBrightnessAt = now
            try {
                val img = frame.acquireCameraImage()
                try {
                    val plane = img.planes[0]
                    val buf = plane.buffer
                    val rs = plane.rowStride
                    var sum = 0L
                    var n = 0
                    var y = 0
                    while (y < img.height) {
                        var x = 0
                        while (x < img.width) {
                            sum += (buf.get(y * rs + x).toInt() and 0xff)
                            n++
                            x += 24
                        }
                        y += 24
                    }
                    if (n > 0) brightness = sum.toDouble() / n
                } finally {
                    img.close()
                }
            } catch (_: Exception) {
            }
        }

        val camera = frame.camera
        val w = sceneView.width
        val h = sceneView.height
        var hitMap: Map<String, Any?> = mapOf("hit" to false)

        if (camera.trackingState == TrackingState.TRACKING && w > 0 && h > 0) {
            val hits = frame.hitTest(w / 2f, h / 2f).filter {
                val t = it.trackable
                t is Plane && t.trackingState == TrackingState.TRACKING && t.subsumedBy == null
            }
            val inPoly = hits.firstOrNull { (it.trackable as Plane).isPoseInPolygon(it.hitPose) }
            val hit = inPoly ?: hits.firstOrNull()
            if (hit != null) {
                val pose = hit.hitPose
                val pos = Float3(pose.tx(), pose.ty(), pose.tz())
                val q = pose.rotationQuaternion
                val good = inPoly != null
                val ret = (if (good) reticle else reticleW) ?: CylinderNode(
                    engine = engine, radius = 0.045f, height = 0.003f,
                    materialInstance = if (good) reticleOk else reticleWeak,
                ).also {
                    sceneView.addChildNode(it)
                    if (good) reticle = it else reticleW = it
                }
                (if (good) reticleW else reticle)?.isVisible = false
                ret.isVisible = true
                ret.position = pos
                ret.quaternion = Quaternion(q[0], q[1], q[2], q[3])

                val lp = lastPoint
                if (rubberEnabled && lp != null) {
                    val rb = rubber ?: CylinderNode(
                        engine = engine, radius = 0.005f, height = 1f, materialInstance = rubberMat,
                    ).also {
                        sceneView.addChildNode(it)
                        rubber = it
                    }
                    rb.isVisible = true
                    placeSegment(rb, lp, Float3(pos.x, lp.y, pos.z))
                } else {
                    rubber?.isVisible = false
                }

                val type = when ((hit.trackable as Plane).type) {
                    Plane.Type.HORIZONTAL_UPWARD_FACING -> "floor"
                    Plane.Type.HORIZONTAL_DOWNWARD_FACING -> "ceiling"
                    Plane.Type.VERTICAL -> "wall"
                    else -> "other"
                }
                hitMap = mapOf(
                    "hit" to true,
                    "x" to pos.x.toDouble(),
                    "y" to pos.y.toDouble(),
                    "z" to pos.z.toDouble(),
                    "plane" to type,
                    "inPolygon" to (inPoly != null),
                    "distance" to hit.distance.toDouble(),
                )
            } else {
                hideReticles()
                rubber?.isVisible = false
            }
        } else {
            hideReticles()
            rubber?.isVisible = false
        }

        if (now - lastAimSent > 100) {
            lastAimSent = now
            val payload = HashMap<String, Any?>(hitMap)
            payload["tracking"] = camera.trackingState.name
            payload["failure"] = camera.trackingFailureReason.name
            payload["brightness"] = brightness
            payload["hints"] = hints.map { listOf(it.x.toDouble(), it.y.toDouble(), it.z.toDouble()) }
            // The aim line (camera through the screen centre), for measuring
            // against the room's own walls where ARCore found no surface.
            if (camera.trackingState == TrackingState.TRACKING) {
                mats(camera)?.let { m ->
                    val x = 0f
                    val y = 0f
                    val n = FloatArray(4)
                    val f = FloatArray(4)
                    Matrix.multiplyMV(n, 0, m.inv, 0, floatArrayOf(x, y, -1f, 1f), 0)
                    Matrix.multiplyMV(f, 0, m.inv, 0, floatArrayOf(x, y, 1f, 1f), 0)
                    val o = Float3(n[0] / n[3], n[1] / n[3], n[2] / n[3])
                    val d = normalize(Float3(f[0] / f[3], f[1] / f[3], f[2] / f[3]) - o)
                    payload["ray"] = listOf(o.x, o.y, o.z, d.x, d.y, d.z).map { it.toDouble() }
                }
            }
            channel.invokeMethod("onAim", payload)
        }

        if (now - lastHintsAt > 300) {
            lastHintsAt = now
            computeHints()
        }
        runDetection(frame, now)
        runCornerFinder(frame, now)
    }

    // ---------- corners from the camera picture ----------

    private class Mats(val vp: FloatArray, val inv: FloatArray, val vw: Float, val vh: Float)

    private fun mats(cam: Camera): Mats? {
        val vw = sceneView.width.toFloat()
        val vh = sceneView.height.toFloat()
        if (vw <= 0 || vh <= 0) return null
        val view = FloatArray(16)
        val proj = FloatArray(16)
        cam.getViewMatrix(view, 0)
        cam.getProjectionMatrix(proj, 0, 0.05f, 100f)
        val vp = FloatArray(16)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)
        val inv = FloatArray(16)
        if (!Matrix.invertM(inv, 0, vp, 0)) return null
        return Mats(vp, inv, vw, vh)
    }

    /** World point -> view pixels, or null if behind the camera. */
    private fun toView(m: Mats, p: Float3): FloatArray? {
        val c = FloatArray(4)
        Matrix.multiplyMV(c, 0, m.vp, 0, floatArrayOf(p.x, p.y, p.z, 1f), 0)
        if (c[3] <= 1e-4f) return null
        return floatArrayOf((c[0] / c[3] + 1f) / 2f * m.vw, (1f - c[1] / c[3]) / 2f * m.vh)
    }

    /** Where the ray through view pixel (px, py) meets the floor, or null. */
    private fun floorAt(m: Mats, px: Float, py: Float, floorY: Float): Float3? {
        val x = 2f * px / m.vw - 1f
        val y = 1f - 2f * py / m.vh
        val n = FloatArray(4)
        val f = FloatArray(4)
        Matrix.multiplyMV(n, 0, m.inv, 0, floatArrayOf(x, y, -1f, 1f), 0)
        Matrix.multiplyMV(f, 0, m.inv, 0, floatArrayOf(x, y, 1f, 1f), 0)
        val o = Float3(n[0] / n[3], n[1] / n[3], n[2] / n[3])
        val d = normalize(Float3(f[0] / f[3], f[1] / f[3], f[2] / f[3]) - o)
        if (d.y > -0.05f) return null
        val t = (floorY - o.y) / d.y
        return if (t > 0f && t < 6f) o + d * t else null
    }

    private fun movedSince(a: Pose, b: Pose): Boolean {
        val moved = length(Float3(a.tx() - b.tx(), a.ty() - b.ty(), a.tz() - b.tz()))
        val q1 = a.rotationQuaternion
        val q2 = b.rotationQuaternion
        val qd = abs(q1[0] * q2[0] + q1[1] * q2[1] + q1[2] * q2[2] + q1[3] * q2[3]).coerceAtMost(1f)
        return moved > 0.04f || Math.toDegrees(2.0 * acos(qd.toDouble())) > 3.0
    }

    /**
     * Floor step: look for a wall/floor corner in the camera picture around
     * the aim ring and offer it as a suggested corner (green dot).
     */
    private fun runCornerFinder(frame: Frame, now: Long) {
        cvPending?.let {
            cvPending = null
            resolveCorner(frame, it, now)
        }
        if (cvHint != null && now - cvHintAt > 1500) cvHint = null
        if (!cvEnabled || guidesClosed || cvBusy || now - lastCvAt < 250) return
        val cam = frame.camera
        if (cam.trackingState != TrackingState.TRACKING) return
        val floorY = knownFloorY ?: planeFloorY ?: return
        val m = mats(cam) ?: return
        val aim = floorAt(m, m.vw / 2, m.vh / 2, floorY) ?: return
        val a = toView(m, aim) ?: return
        val u = toView(m, aim + Float3(0f, 0.3f, 0f)) ?: return
        val img = FloatArray(4)
        try {
            frame.transformCoordinates2d(
                Coordinates2d.VIEW, floatArrayOf(a[0], a[1], u[0], u[1]), Coordinates2d.IMAGE_PIXELS, img,
            )
        } catch (_: Exception) {
            return
        }
        lastCvAt = now
        val gray: ByteArray
        val iw: Int
        val ih: Int
        val stride: Int
        try {
            val image = frame.acquireCameraImage()
            try {
                val pl = image.planes[0]
                iw = image.width
                ih = image.height
                stride = pl.rowStride
                val buf = pl.buffer
                buf.rewind()
                gray = ByteArray(buf.remaining())
                buf.get(gray)
            } finally {
                image.close()
            }
        } catch (_: Exception) {
            return
        }
        val pose = cam.pose
        cvBusy = true
        bgScope.launch {
            try {
                val half = (kotlin.math.min(iw, ih) * 0.19f).toInt()
                val r = CornerFinder.find(
                    gray, iw, ih, stride, img[0], img[1], half, img[2] - img[0], img[3] - img[1],
                )
                if (r != null) cvPending = CvPending(r.x, r.y, pose, floorY)
            } catch (e: Throwable) {
                Log.e(TAG, "corner finder", e)
            } finally {
                cvBusy = false
            }
        }
    }

    private fun resolveCorner(frame: Frame, p: CvPending, now: Long) {
        val cam = frame.camera
        if (movedSince(cam.pose, p.pose)) return
        val m = mats(cam) ?: return
        val v = FloatArray(2)
        frame.transformCoordinates2d(Coordinates2d.IMAGE_PIXELS, floatArrayOf(p.x, p.y), Coordinates2d.VIEW, v)
        var c = floorAt(m, v[0], v[1], p.floorY) ?: return
        // Rugs and floor tiles: above a real corner there is wall, not more floor.
        val camPos = Float3(cam.pose.tx(), cam.pose.ty(), cam.pose.tz())
        val above = toView(m, c + Float3(0f, 0.15f, 0f)) ?: return
        val floorBehind = frame.hitTest(above[0], above[1]).any {
            val t = it.trackable
            val hp = Float3(it.hitPose.tx(), it.hitPose.ty(), it.hitPose.tz())
            t is Plane && t.type == Plane.Type.HORIZONTAL_UPWARD_FACING &&
                t.trackingState == TrackingState.TRACKING &&
                abs(hp.y - p.floorY) < 0.06f &&
                length(hp - camPos) > length(c - camPos) + 0.12f
        }
        if (floorBehind) return
        // Steady the dot: average with the last one when it is close.
        cvHint?.let { if (length(it - c) < 0.06f) c = (it + c) * 0.5f }
        cvHint = c
        cvHintAt = now
    }

    // ---------- corner hints ----------

    private fun nearPlane(plane: Plane, p: Float3): Boolean {
        val local = plane.centerPose.inverse().transformPoint(floatArrayOf(p.x, plane.centerPose.ty(), p.z))
        return abs(local[0]) <= plane.extentX / 2 + 0.5f && abs(local[2]) <= plane.extentZ / 2 + 0.5f
    }

    /** Corner candidates where two detected walls (>= 30 degrees apart) meet the floor. */
    private fun computeHints() {
        val session = sceneView.session ?: return
        val planes = try {
            session.getAllTrackables(Plane::class.java)
                .filter { it.trackingState == TrackingState.TRACKING && it.subsumedBy == null }
        } catch (_: Exception) {
            return
        }
        val floorY = knownFloorY
            ?: planes.filter { it.type == Plane.Type.HORIZONTAL_UPWARD_FACING }
                .minByOrNull { it.centerPose.ty() }?.centerPose?.ty()
            ?: return
        planeFloorY = floorY
        val walls = planes.filter { it.type == Plane.Type.VERTICAL && max(it.extentX, it.extentZ) > 0.3f }
        val out = mutableListOf<Float3>()
        for (i in walls.indices) {
            for (j in i + 1 until walls.size) {
                val a = walls[i]
                val b = walls[j]
                val na = a.centerPose.yAxis
                val nb = b.centerPose.yAxis
                val ax = na[0]; val az = na[2]; val bx = nb[0]; val bz = nb[2]
                val det = ax * bz - az * bx
                val norm = kotlin.math.hypot(ax, az) * kotlin.math.hypot(bx, bz)
                if (norm < 1e-4f || abs(det) / norm < 0.5f) continue
                val da = ax * a.centerPose.tx() + az * a.centerPose.tz()
                val db = bx * b.centerPose.tx() + bz * b.centerPose.tz()
                val p = Float3((da * bz - az * db) / det, floorY, (ax * db - da * bx) / det)
                if (!nearPlane(a, p) || !nearPlane(b, p)) continue
                if (out.any { length(it - p) < 0.15f }) continue
                if (guidePts.any { length(it - p) < 0.15f }) continue
                out.add(p)
            }
        }
        cvHint?.let { h ->
            if (!guidesClosed && out.none { length(it - h) < 0.15f } && guidePts.none { length(it - h) < 0.15f }) {
                out.add(h)
            }
        }
        hints = out
        while (hintNodes.size < out.size) {
            val n = SphereNode(engine = engine, radius = 0.035f, materialInstance = hintMat)
            sceneView.addChildNode(n)
            hintNodes.add(n)
        }
        hintNodes.forEachIndexed { i, n ->
            if (i < out.size) {
                n.position = out[i]
                n.isVisible = aimEnabled
            } else {
                n.isVisible = false
            }
        }
    }

    // ---------- door / window detection ----------

    fun handleSetDetection(call: MethodCall, result: MethodChannel.Result) {
        detectEnabled = call.argument<Boolean>("enabled") ?: false
        detThreshold = (call.argument<Number>("threshold") ?: 0.35).toFloat()
        if (detectEnabled && detector == null && !detectLoading) {
            detectLoading = true
            bgScope.launch {
                try {
                    val key = FlutterInjector.instance().flutterLoader()
                        .getLookupKeyForAsset("assets/models/door_window.onnx")
                    val bytes = sceneView.context.assets.open(key).use { it.readBytes() }
                    val d = DoorWindowDetector(bytes)
                    if (destroyed) {
                        d.close() // the screen closed while loading
                        return@launch
                    }
                    detector = d
                    mainScope.launch {
                        channel.invokeMethod("onDetectorStatus", mapOf("ready" to true))
                    }
                } catch (e: Throwable) {
                    Log.e(TAG, "detector load", e)
                    mainScope.launch {
                        channel.invokeMethod("onDetectorStatus", mapOf("ready" to false, "error" to (e.message ?: "$e")))
                    }
                } finally {
                    detectLoading = false
                }
            }
        }
        result.success(null)
    }

    /** Clockwise rotation that makes the camera image upright on screen. */
    private fun imageRotation(frame: Frame): Int {
        val out = FloatArray(4)
        frame.transformCoordinates2d(
            Coordinates2d.IMAGE_NORMALIZED, floatArrayOf(0f, 0f, 1f, 0f),
            Coordinates2d.VIEW_NORMALIZED, out,
        )
        val dx = out[2] - out[0]
        val dy = out[3] - out[1]
        return if (abs(dx) > abs(dy)) (if (dx > 0) 0 else 180) else (if (dy > 0) 90 else 270)
    }

    private fun runDetection(frame: Frame, now: Long) {
        val det = detector ?: return
        if (!detectEnabled) return
        pending?.let {
            pending = null
            resolveDetections(frame, it)
        }
        if (detectBusy || now - lastDetectAt < 450) return
        if (frame.camera.trackingState != TrackingState.TRACKING) return
        lastDetectAt = now
        val yuv = try {
            val img = frame.acquireCameraImage()
            try { DoorWindowDetector.copyYuv(img) } finally { img.close() }
        } catch (_: Exception) {
            return
        }
        val rotation = imageRotation(frame)
        val pose = frame.camera.pose
        detectBusy = true
        bgScope.launch {
            try {
                val (argb, w, h) = DoorWindowDetector.yuvToArgbRotated(yuv, rotation)
                val dets = det.detect(argb, w, h, detThreshold)
                pending = Pending(dets, rotation, yuv.w, yuv.h, pose)
            } catch (e: Throwable) {
                Log.e(TAG, "detect", e)
            } finally {
                detectBusy = false
                // The screen closed while this detection ran: close the model now.
                if (destroyed) closeDetector()
            }
        }
    }

    private fun resolveDetections(frame: Frame, p: Pending) {
        val cam = frame.camera
        // Skip results if the phone moved since the photo was taken.
        val moved = length(
            Float3(cam.pose.tx() - p.pose.tx(), cam.pose.ty() - p.pose.ty(), cam.pose.tz() - p.pose.tz())
        )
        val q1 = cam.pose.rotationQuaternion
        val q2 = p.pose.rotationQuaternion
        val qd = abs(q1[0] * q2[0] + q1[1] * q2[1] + q1[2] * q2[2] + q1[3] * q2[3]).coerceAtMost(1f)
        val turnedDeg = Math.toDegrees(2.0 * acos(qd.toDouble()))
        val vw = sceneView.width.toFloat()
        val vh = sceneView.height.toFloat()
        if (vw <= 0 || vh <= 0) return
        if (moved > 0.05f || turnedDeg > 4.0) {
            channel.invokeMethod("onDetections", mapOf("moving" to true, "items" to emptyList<Any>()))
            return
        }

        val view = FloatArray(16)
        val proj = FloatArray(16)
        cam.getViewMatrix(view, 0)
        cam.getProjectionMatrix(proj, 0, 0.05f, 100f)
        val vp = FloatArray(16)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)
        val inv = FloatArray(16)
        if (!Matrix.invertM(inv, 0, vp, 0)) return

        fun ray(px: Float, py: Float): Pair<Float3, Float3> {
            val x = 2f * px / vw - 1f
            val y = 1f - 2f * py / vh
            val n = FloatArray(4)
            val f = FloatArray(4)
            Matrix.multiplyMV(n, 0, inv, 0, floatArrayOf(x, y, -1f, 1f), 0)
            Matrix.multiplyMV(f, 0, inv, 0, floatArrayOf(x, y, 1f, 1f), 0)
            val o = Float3(n[0] / n[3], n[1] / n[3], n[2] / n[3])
            val e = Float3(f[0] / f[3], f[1] / f[3], f[2] / f[3])
            return o to normalize(e - o)
        }

        fun wallPlaneAt(px: Float, py: Float): Plane? =
            frame.hitTest(px, py).map { it.trackable }.firstOrNull {
                it is Plane && it.type == Plane.Type.VERTICAL && it.trackingState == TrackingState.TRACKING &&
                    it.subsumedBy == null
            } as Plane?

        val items = mutableListOf<Map<String, Any?>>()
        for (d in p.dets) {
            // Upright image corners: BL, BR, TR, TL, centre.
            val up = floatArrayOf(
                d.l, d.b, d.r, d.b, d.r, d.t, d.l, d.t, (d.l + d.r) / 2, (d.t + d.b) / 2,
            )
            val img = FloatArray(10)
            for (i in 0 until 5) {
                val (ix, iy) = DoorWindowDetector.unrotate(up[2 * i], up[2 * i + 1], p.rotation, p.imgW, p.imgH)
                img[2 * i] = ix
                img[2 * i + 1] = iy
            }
            val vpts = FloatArray(10)
            frame.transformCoordinates2d(Coordinates2d.IMAGE_PIXELS, img, Coordinates2d.VIEW, vpts)
            val xs = listOf(vpts[0], vpts[2], vpts[4], vpts[6])
            val ys = listOf(vpts[1], vpts[3], vpts[5], vpts[7])
            val bw = xs.max() - xs.min()
            val bh = ys.max() - ys.min()
            val cx = vpts[8]
            val cy = vpts[9]

            val plane = wallPlaneAt(cx, cy)
                ?: wallPlaneAt(xs.min() - 0.12f * bw, cy)
                ?: wallPlaneAt(xs.max() + 0.12f * bw, cy)
                ?: wallPlaneAt(cx, ys.min() - 0.1f * bh)

            var corners: List<List<Double>>? = null
            if (plane != null) {
                val pose = plane.centerPose
                val nArr = pose.yAxis
                val nrm = Float3(nArr[0], nArr[1], nArr[2])
                val p0 = Float3(pose.tx(), pose.ty(), pose.tz())
                val pts = (0 until 4).mapNotNull { i ->
                    val (o, dir) = ray(vpts[2 * i], vpts[2 * i + 1])
                    val den = dot(nrm, dir)
                    if (abs(den) < 1e-4f) return@mapNotNull null
                    val t = dot(nrm, p0 - o) / den
                    if (t <= 0f || t > 8f) return@mapNotNull null
                    val hit = o + dir * t
                    listOf(hit.x.toDouble(), hit.y.toDouble(), hit.z.toDouble())
                }
                if (pts.size == 4) corners = pts
            }
            items.add(
                mapOf(
                    "label" to (if (d.cls == 0) "door" else "window"),
                    "score" to d.score.toDouble(),
                    "box" to listOf(
                        (xs.min() / vw).toDouble(), (ys.min() / vh).toDouble(),
                        (xs.max() / vw).toDouble(), (ys.max() / vh).toDouble(),
                    ),
                    "corners" to corners, // BL, BR, TR, TL in world metres, or null
                )
            )
        }
        channel.invokeMethod("onDetections", mapOf("moving" to false, "items" to items))
    }

    private fun hideReticles() {
        reticle?.isVisible = false
        reticleW?.isVisible = false
    }

    private fun closeDetector() {
        val d = synchronized(this) { detector.also { detector = null } }
        try { d?.close() } catch (_: Exception) {}
    }

    fun destroy() {
        destroyed = true
        detectEnabled = false
        mainScope.cancel()
        // A running detection still uses the model: it closes it when it ends.
        if (!detectBusy) closeDetector()
        guideNodes.clear()
        reticle = null
        reticleW = null
        rubber = null
    }
}
