import 'dart:math' show sqrt;
import 'dart:typed_data';

import 'package:ar_flutter_plugin_2/datatypes/config_planedetection.dart';
import 'package:ar_flutter_plugin_2/models/ar_anchor.dart';
import 'package:ar_flutter_plugin_2/models/ar_hittest_result.dart';
import 'package:ar_flutter_plugin_2/utils/json_converters.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vector_math/vector_math_64.dart';

// Type definitions to enforce a consistent use of the API
typedef ARHitResultHandler = void Function(List<ARHitTestResult> hits);
typedef ARPlaneResultHandler = void Function(int planeCount);
typedef ErrorHandler = void Function(String error);

/// Manages the session configuration, parameters and events of an [ARView]
class ARSessionManager {
  /// Platform channel used for communication from and to [ARSessionManager]
  late MethodChannel _channel;

  /// Debugging status flag. If true, all platform calls are printed. Defaults to false.
  final bool debug;

  /// Context of the [ARView] widget that this manager is attributed to
  final BuildContext buildContext;

  /// Determines the types of planes ARCore and ARKit should show
  final PlaneDetectionConfig planeDetectionConfig;

  /// Receives hit results from user taps with tracked planes or feature points
  late ARHitResultHandler onPlaneOrPointTap;

  /// Receives total number of Planes when a plane is detected and added to the view
  late ARPlaneResultHandler onPlaneDetected;

  /// Callback that is triggered once error is triggered
  ErrorHandler? onError;

  /// RoomScan: live result of the hit test at the screen centre (~10 Hz).
  /// Keys: hit (bool), x, y, z, plane (floor|wall|ceiling|other), inPolygon (bool),
  /// distance (m), tracking (String), failure (String?), brightness (0-255, -1 unknown).
  void Function(Map<String, dynamic> aim)? onAim;

  /// RoomScan: door/window detections (~2 Hz). Keys: moving (bool), items:
  /// list of {label: door|window, score, box: [l,t,r,b] 0..1 of the view,
  /// corners: [[x,y,z] x4] BL, BR, TR, TL in world metres or null}.
  void Function(Map<String, dynamic> result)? onDetections;

  /// RoomScan: detector model loaded ({ready: true}) or failed ({ready: false, error}).
  void Function(Map<String, dynamic> status)? onDetectorStatus;

  /// RoomScan: tracking failure reason changes (null = tracking fine).
  void Function(String? reason)? onTrackingFailure;

  ARSessionManager(int id, this.buildContext, this.planeDetectionConfig,
      {this.debug = false}) {
    _channel = MethodChannel('arsession_$id');
    _channel.setMethodCallHandler(_platformCallHandler);
    if (debug) {
      print("ARSessionManager initialized");
    }
  }

  /// Returns the camera pose in Matrix4 format with respect to the world coordinate system of the [ARView]
  Future<Matrix4?> getCameraPose() async {
    try {
      final serializedCameraPose =
          await _channel.invokeMethod<List<dynamic>>('getCameraPose', {});
      return MatrixConverter().fromJson(serializedCameraPose!);
    } catch (e) {
      print('Error caught: ' + e.toString());
      return null;
    }
  }

  /// Returns the given anchor pose in Matrix4 format with respect to the world coordinate system of the [ARView]
  Future<Matrix4?> getPose(ARAnchor anchor) async {
    try {
      if (anchor.name.isEmpty) {
        throw Exception("Anchor can not be resolved. Anchor name is empty.");
      }
      final serializedCameraPose =
          await _channel.invokeMethod<List<dynamic>>('getAnchorPose', {
        "anchorId": anchor.name,
      });
      return MatrixConverter().fromJson(serializedCameraPose!);
    } catch (e) {
      print('Error caught: ' + e.toString());
      return null;
    }
  }

  /// Returns the distance in meters between @anchor1 and @anchor2.
  Future<double?> getDistanceBetweenAnchors(
      ARAnchor anchor1, ARAnchor anchor2) async {
    var anchor1Pose = await getPose(anchor1);
    var anchor2Pose = await getPose(anchor2);
    var anchor1Translation = anchor1Pose?.getTranslation();
    var anchor2Translation = anchor2Pose?.getTranslation();
    if (anchor1Translation != null && anchor2Translation != null) {
      return getDistanceBetweenVectors(anchor1Translation, anchor2Translation);
    } else {
      return null;
    }
  }

  /// Returns the distance in meters between @anchor and device's camera.
  Future<double?> getDistanceFromAnchor(ARAnchor anchor) async {
    Matrix4? cameraPose = await getCameraPose();
    Matrix4? anchorPose = await getPose(anchor);
    Vector3? cameraTranslation = cameraPose?.getTranslation();
    Vector3? anchorTranslation = anchorPose?.getTranslation();
    if (anchorTranslation != null && cameraTranslation != null) {
      return getDistanceBetweenVectors(anchorTranslation, cameraTranslation);
    } else {
      return null;
    }
  }

  /// Returns the distance in meters between @vector1 and @vector2.
  double getDistanceBetweenVectors(Vector3 vector1, Vector3 vector2) {
    num dx = vector1.x - vector2.x;
    num dy = vector1.y - vector2.y;
    num dz = vector1.z - vector2.z;
    double distance = sqrt(dx * dx + dy * dy + dz * dz);
    return distance;
  }

  //Disable Camera
  void disableCamera() {
    _channel.invokeMethod<void>('disableCamera');
  }

  //Enable Camera
  void enableCamera() {
    _channel.invokeMethod<void>('enableCamera');
  }

  //Show or hide planes
  void showPlanes(bool showPlanes) {
    _channel.invokeMethod<void>('showPlanes', {
      "showPlanes": showPlanes,
    });
  }

  Future<void> _platformCallHandler(MethodCall call) {
    if (debug) {
      print('_platformCallHandler call ${call.method} ${call.arguments}');
    }
    try {
      switch (call.method) {
        case 'onError':
          if (onError != null) {
            onError!(call.arguments[0]);
            print(call.arguments);
          } else {
            ScaffoldMessenger.of(buildContext).showSnackBar(SnackBar(
                content: Text(call.arguments[0]),
                action: SnackBarAction(
                    label: 'HIDE',
                    onPressed: ScaffoldMessenger.of(buildContext)
                        .hideCurrentSnackBar)));
          }
          break;
        case 'onPlaneOrPointTap':
          if (onPlaneOrPointTap != null) {
            final rawHitTestResults = call.arguments as List<dynamic>;
            final serializedHitTestResults = rawHitTestResults
                .map(
                    (hitTestResult) => Map<String, dynamic>.from(hitTestResult))
                .toList();
            final hitTestResults = serializedHitTestResults.map((e) {
              return ARHitTestResult.fromJson(e);
            }).toList();
            onPlaneOrPointTap(hitTestResults);
          }
          break;
        case 'onPlaneDetected':
          if (onPlaneDetected != null) {
            final planeCountResult = call.arguments as int;
            onPlaneDetected(planeCountResult);
          }
          break;
        case 'dispose':
          _channel.invokeMethod<void>("dispose");
          break;
        case 'onAim':
          onAim?.call(Map<String, dynamic>.from(call.arguments as Map));
          break;
        case 'onDetections':
          onDetections?.call(Map<String, dynamic>.from(call.arguments as Map));
          break;
        case 'onDetectorStatus':
          onDetectorStatus
              ?.call(Map<String, dynamic>.from(call.arguments as Map));
          break;
        case 'onTrackingFailure':
          onTrackingFailure?.call(call.arguments as String?);
          break;
        default:
          if (debug) {
            print('Unimplemented method ${call.method} ');
          }
      }
    } catch (e) {
      print('Error caught: ' + e.toString());
    }
    return Future.value();
  }

  /// Function to initialize the platform-specific AR view. Can be used to initially set or update session settings.
  /// [customPlaneTexturePath] refers to flutter assets from the app that is calling this function, NOT to assets within this plugin. Make sure
  /// the assets are correctly registered in the pubspec.yaml of the parent app (e.g. the ./example app in this plugin's repo)
  onInitialize({
    bool showAnimatedGuide = true,
    bool showFeaturePoints = false,
    bool showPlanes = true,
    String? customPlaneTexturePath,
    bool showWorldOrigin = false,
    bool handleTaps = true,
    bool handlePans = false, // nodes are not draggable by default
    bool handleRotation = false, // nodes can not be rotated by default
  }) {
    _channel.invokeMethod<void>('init', {
      'showAnimatedGuide': showAnimatedGuide,
      'showFeaturePoints': showFeaturePoints,
      'planeDetectionConfig': planeDetectionConfig.index,
      'showPlanes': showPlanes,
      'customPlaneTexturePath': customPlaneTexturePath,
      'showWorldOrigin': showWorldOrigin,
      'handleTaps': handleTaps,
      'handlePans': handlePans,
      'handleRotation': handleRotation,
    });
  }

  /// Dispose the AR view on the platforms to pause the scenes and disconnect the platform handlers.
  /// You should call this before removing the AR view to prevent out of memory erros
  dispose() async {
    try {
      await _channel.invokeMethod<void>("dispose");
    } catch (e) {
      print(e);
    }
  }

  /// Returns a future ImageProvider that contains a screenshot of the current AR Scene
  /// RoomScan: draw measurement guides in the AR scene.
  /// [points] world positions [x,y,z]; [closed] joins last to first;
  /// [wallHeight] > 0 shows translucent wall surfaces of that height;
  /// [rubberBand] draws a live line from the last point to the aim reticle;
  /// [openings] list of {a:[x,y,z], b:[x,y,z], bottom, top}.
  Future<void> setGuides({
    required List<List<double>> points,
    bool closed = false,
    double wallHeight = 0,
    double floorY = 0,
    bool rubberBand = true,
    List<Map<String, dynamic>> openings = const [],
    List<int> levels = const [],
    int selected = -1,
    List<List<double>> extraPoints = const [],
    bool extraLines = false,
    List<Map<String, dynamic>> others = const [],
    bool cornerFinder = true,
  }) async {
    try {
      await _channel.invokeMethod<void>('setGuides', {
        'points': points,
        'closed': closed,
        'wallHeight': wallHeight,
        'floorY': floorY,
        'rubberBand': rubberBand,
        'openings': openings,
        'levels': levels,
        'selected': selected,
        'extraPoints': extraPoints,
        'extraLines': extraLines,
        'others': others,
        'cornerFinder': cornerFinder,
      });
    } catch (e) {
      if (debug) print('setGuides failed: $e');
    }
  }

  /// RoomScan: turn the centre aim reticle and onAim events on/off.
  Future<void> setAimEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setAimEnabled', {'enabled': enabled});
    } catch (_) {}
  }

  /// RoomScan: automatic door / window detection on/off.
  Future<void> setDetection(bool enabled, {double threshold = 0.35}) async {
    try {
      await _channel.invokeMethod<void>(
          'setDetection', {'enabled': enabled, 'threshold': threshold});
    } catch (_) {}
  }

  /// RoomScan: switch the camera flash (torch). Returns false if unsupported.
  Future<bool> setTorch(bool on) async {
    try {
      return await _channel.invokeMethod<bool>('setTorch', {'on': on}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// RoomScan: camera + AR overlay as JPEG bytes, or null.
  Future<Uint8List?> snapshotBytes() async {
    try {
      return await _channel.invokeMethod<Uint8List>('snapshot');
    } catch (_) {
      return null;
    }
  }

  Future<ImageProvider> snapshot() async {
    final result = await _channel.invokeMethod<Uint8List>('snapshot');
    return MemoryImage(result!);
  }
}
