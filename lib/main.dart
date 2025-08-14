import 'dart:convert';
import 'package:flame/game.dart';
import 'package:flame/components.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'dart:math' as math;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  final game = MyGame();

  runApp(
    GameWidget(
      game: game,
      overlayBuilderMap: {
        'GameOver': (context, MyGame g) {
          return Center(
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'GAME OVER',
                    style: TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () {
                      g.onRestart();
                    },
                    child: const Text('Restart'),
                  ),
                ],
              ),
            ),
          );
        },
      },
      initialActiveOverlays: const [],
    ),
  );
}


class MyPlane extends SpriteComponent with HasGameRef<FlameGame> {
  MyPlane({
    required Sprite sprite,
    required Vector2 position,
    required Vector2 size,
  }) : super(sprite: sprite, position: position, size: size);

  void setY(double newY) {
    position.y = newY.clamp(0, gameRef.size.y - size.y);
  }
}



class MyGame extends FlameGame {
  late SpriteComponent background;
  late MyPlane plane;
  late Obstacle ufo;
  late Sprite ufoSprite;
  double rollAngleRaw = 0.0;      // last value from HTTP
  double rollAngleFiltered = 0.0; // smoothed value for rendering
  double spawnTimer = 0.0; // timer for spawning UFOs
  final double spawnInterval = 2.0; // seconds
  final math.Random random = math.Random();
  bool introDone = false;
  double introTime = 0.0; // elapsed time for intro animation
  final double introDuration = 3.0; // seconds to reach x=800
  bool isGameOver = false;
  late final http.Client _client;
  Duration fetchInterval = const Duration(milliseconds: 40); // 25 Hz
  Duration httpTimeout   = const Duration(milliseconds: 120);
  bool _running = true;

  @override
  Future<void> onLoad() async {
    _client = http.Client();  
    final bgSprite = await loadSprite('background.png');
    background = SpriteComponent(
      sprite: bgSprite,
      size: canvasSize,
      position: Vector2.zero(),
      priority: -1,
    );
    add(background);

    final planeSprite = await loadSprite('plane.png');
    plane = MyPlane(
      sprite: planeSprite,
      position: Vector2(0, size.y / 2),
      size: Vector2(100, 100),
    );
    add(plane);

    ufoSprite = await loadSprite('ufo.png');

    fetchRollAngleLoop();
  }

  void triggerGameOver() {
  if (isGameOver) return;
  isGameOver = true;
  pauseEngine();              // stop updates
  overlays.add('GameOver');   // show overlay
}

@override
void onRemove() {
  _running = false;
  _client.close();
  super.onRemove();
}

void onRestart() {
  // Clear obstacles
  children.whereType<Obstacle>().toList().forEach((o) => o.removeFromParent());

  // Reset plane & timers
  plane.position = Vector2(0, size.y / 2);
  rollAngleRaw = 0.0;
  rollAngleFiltered = 0.0;
  spawnTimer = 0.0;

  // Re-run intro animation
  introTime = 0.0;
  introDone = false;

  // Hide overlay & resume
  isGameOver = false;
  overlays.remove('GameOver');
  resumeEngine();
}


void fetchRollAngleLoop() async {
  while (_running) {
    final start = DateTime.now();
    try {
      final res = await _client
          .get(
            Uri.parse('http://192.168.4.1/deviceData'),
            headers: {'Connection': 'keep-alive'},
          )
          .timeout(httpTimeout);

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final v = (data['roll'] as num?)?.toDouble();
        if (v != null) {
          rollAngleRaw = v;
        }
      }
    } catch (_) {
      // swallow; we'll try again next tick
    }

    // Pace to ~25 Hz total loop rate
    final elapsed = DateTime.now().difference(start);
    final wait = fetchInterval - elapsed;
    if (wait > Duration.zero) {
      await Future.delayed(wait);
    } else {
      // if request already took longer than interval, loop immediately
      await Future.delayed(Duration.zero);
    }
  }
}

double mapRange(double x, double inMin, double inMax, double outMin, double outMax) {
  return outMin + (outMax - outMin) * ((x - inMin) / (inMax - inMin));
}

@override
void update(double dt) {
  super.update(dt);

  if (isGameOver) return; // safety

  if (!introDone) {
      // animate plane from x=0 → x=800
      introTime += dt;
      double t = (introTime / introDuration).clamp(0.0, 1.0);
      // Smooth ease-out movement
      t = 1 - math.pow(1 - t, 3).toDouble();
      plane.position.x = 0 + (250 - 0) * t;

      if (t >= 1.0) {
        introDone = true; // intro finished
      }
      return; // skip rest until intro is done
    }

  // const lambda = 8.0;
  // final alpha = 1 - math.exp(-lambda * dt);
  // rollAngleFiltered += (rollAngleRaw - rollAngleFiltered) * alpha;

  // clamp to [-90, 90]
  // final clamped = rollAngleFiltered.clamp(-90.0, 90.0);

  // // map roll → y: [-90..90] → [800..400]
  // final targetY = mapRange(clamped as double, -90, 90, 600, 200);

  // // follow target smoothly
  // const moveLambda = 12.0;
  // final moveAlpha = 1 - math.exp(-moveLambda * dt);
  // final newY = plane.position.y + (targetY - plane.position.y) * moveAlpha;

  // plane.setY(newY);

   final double clamped = rollAngleRaw.clamp(-120.0, 120.0);

   final double t = (clamped + 120.0) / 240.0;

     final double minY = 0;                         // top
  final double maxY = size.y - plane.size.y;     // bottom

   final double targetY = maxY - t * (maxY - minY);   // +120 -> top, -120 -> bottom

const moveLambda = 2.0; // higher = snappier, lower lag
final moveAlpha = 1 - math.exp(-moveLambda * dt);
final newY = plane.position.y + (targetY - plane.position.y) * moveAlpha;
plane.setY(newY);




    spawnTimer += dt;
    if (spawnTimer >= spawnInterval) {
      spawnTimer = 0.0;

      final randomY = random.nextDouble() * (size.y * 0.7); // 70% screen height
        final ufo = Obstacle(
          sprite: ufoSprite,
          size: Vector2(100, 100),
          position: Vector2(size.x, randomY),
          speed: 80,
        );
        
        add(ufo);

    // --- proximity check: nose-biased circle on the plane ---
    const double noseOffsetXFrac = 0.70; // 0.0 = left edge, 1.0 = right edge
    const double noseOffsetYFrac = 0.50; // vertical middle
    const double noseRadiusFrac  = 0.28; // fraction of min(size) → smaller, tighter hitbox
    const double nearMarginPx    = 5.0;  // "near" margin
    
    final Vector2 planeNoseCenter = plane.position +
        Vector2(plane.size.x * noseOffsetXFrac, plane.size.y * noseOffsetYFrac);
    final double planeNoseRadius =
        math.min(plane.size.x, plane.size.y) * noseRadiusFrac;
    
    for (final o in children.whereType<Obstacle>()) {
      final Vector2 oCenter = o.position + o.size / 2;
      final double oRadius = math.min(o.size.x, o.size.y) / 2;
    
      final double threshold = planeNoseRadius + oRadius + nearMarginPx;
    
      final double dx = planeNoseCenter.x - oCenter.x;
      final double dy = planeNoseCenter.y - oCenter.y;
      final double dist2 = dx * dx + dy * dy;
    
      if (dist2 <= threshold * threshold) {
        triggerGameOver();
        break;
      }
    }
        
    }
}
}


//   class Plane extends SpriteComponent with HasGameRef<FlameGame> {
//   Plane({
//     required Sprite sprite,
//     required Vector2 position,
//     required Vector2 size,
//   }) : super(sprite: sprite, position: position, size: size);

//   void setY(double newY) {
//     position.y = newY.clamp(0, gameRef.size.y - size.y);
//   }
// }


class Obstacle extends SpriteComponent with HasGameRef<FlameGame> {
  final double speed; 

  Obstacle({
    required Sprite sprite,
    required Vector2 position,
    required Vector2 size,
    this.speed = 80, // tweak speed here
  }) : super(sprite: sprite, position: position, size: size);

  @override
  void update(double dt) {
    super.update(dt);

    position.x -= speed * dt;

    if (position.x + size.x < 0) {
      removeFromParent();
    }
   
  }

}


