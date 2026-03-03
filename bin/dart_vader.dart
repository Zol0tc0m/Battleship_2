import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

const int N = 10;
const SHIPS = [5, 4, 3, 3, 2];
enum Cell { e, s, m, h, x }

final StreamController<String> gameLogController = StreamController<String>();

class Ship {
  int size;
  List<Point<int>> coords = [];
  bool sunk = false;
  Ship(this.size);
  bool covers(Point<int> p) => coords.contains(p);
}

class Board {
  List<List<Cell>> g = List.generate(N, (_) => List.filled(N, Cell.e));
  List<Ship> ships = [];
  
  bool inB(Point<int> p) => p.x >= 0 && p.y >= 0 && p.x < N && p.y < N;
  
  bool canPlace(Point<int> st, bool h, int sz) {
    for (int i = 0; i < sz; i++) {
      final p = Point(st.x + (h ? i : 0), st.y + (h ? 0 : i));
      if (!inB(p) || g[p.y][p.x] != Cell.e) return false;
      for (int dy = -1; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++) {
          final n = Point(p.x + dx, p.y + dy);
          if (inB(n) && g[n.y][n.x] == Cell.s) return false;
        }
    }
    return true;
  }

  bool place(Point<int> st, bool h, int sz) {
    if (!canPlace(st, h, sz)) return false;
    final sh = Ship(sz);
    for (int i = 0; i < sz; i++) {
      final p = Point(st.x + (h ? i : 0), st.y + (h ? 0 : i));
      g[p.y][p.x] = Cell.s;
      sh.coords.add(p);
    }
    ships.add(sh);
    return true;
  }

  void markAround(Ship sh) {
    for (var p in sh.coords)
      for (int dy = -1; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++) {
          final n = Point(p.x + dx, p.y + dy);
          if (inB(n) && g[n.y][n.x] == Cell.e) g[n.y][n.x] = Cell.m;
        }
  }

  String shoot(Point<int> p) {
    if (!inB(p)) return 'invalid';
    var c = g[p.y][p.x];
    if (c == Cell.m || c == Cell.h || c == Cell.x) return 'repeat';
    if (c == Cell.e) {
      g[p.y][p.x] = Cell.m;
      return 'miss';
    }
    g[p.y][p.x] = Cell.h;
    for (var s in ships) {
      if (s.covers(p)) {
        if (s.coords.every((cp) => g[cp.y][cp.x] == Cell.h || g[cp.y][cp.x] == Cell.x)) {
          s.sunk = true;
          for (var cp in s.coords) g[cp.y][cp.x] = Cell.x;
          markAround(s);
          return 'sunk';
        }
        return 'hit';
      }
    }
    return 'miss';
  }

  bool allSunk() => ships.every((s) => s.sunk);

  void printB({bool hide = true, String t = ''}) {
    stdout.writeln('\n$t');
    stdout.write('   ');
    for (int i = 0; i < N; i++) stdout.write(' ${String.fromCharCode(65 + i)}');
    stdout.writeln();
    for (int y = 0; y < N; y++) {
      stdout.write((y + 1).toString().padLeft(2) + ' ');
      for (int x = 0; x < N; x++) {
        final c = g[y][x];
        String s = switch (c) {
          Cell.e => hide ? '~' : ' ',
          Cell.s => hide ? '~' : 'S',
          Cell.m => '.',
          Cell.h || Cell.x => 'x'
        };
        stdout.write(' $s');
      }
      stdout.writeln();
    }
  }
}

class Player {
  String name;
  Board own = Board(), view = Board();
  bool ai;
  int shots = 0, hits = 0, miss = 0;
  List<Point<int>> pot = [], tried = [];
  Player(this.name, {this.ai = false});

  void reset() {
    shots = hits = miss = 0;
    pot.clear();
    tried.clear();
    own = Board();
    view = Board();
  }

  void addPot(Point<int> p) {
    for (var d in [Point(1, 0), Point(-1, 0), Point(0, 1), Point(0, -1)]) {
      final n = Point(p.x + d.x, p.y + d.y);
      if (n.x >= 0 && n.y >= 0 && n.x < N && n.y < N)
        if (!tried.contains(n) && !pot.contains(n)) pot.add(n);
    }
  }
}

class AiParams {
  final SendPort sendPort;
  final List<Point<int>> tried;
  final List<Point<int>> pot;
  
  AiParams(this.sendPort, this.tried, this.pot);
}

void aiWorker(AiParams params) {
  sleep(Duration(milliseconds: 100));

  Point<int> result;
  
  List<Point<int>> availablePot = List.from(params.pot);
  availablePot.removeWhere((p) => params.tried.contains(p));

  if (availablePot.isNotEmpty) {
    result = availablePot.first;
  } else {
    final r = Random();
    while (true) {
      final p = Point(r.nextInt(N), r.nextInt(N));
      if (!params.tried.contains(p)) {
        result = p;
        break;
      }
    }
  }
  
  params.sendPort.send(result);
}

Future<Point<int>> computeAiMove(Player p) async {
  final receivePort = ReceivePort();
  
  await Isolate.spawn(
    aiWorker, 
    AiParams(receivePort.sendPort, p.tried, p.pot)
  );

  final result = await receivePort.first as Point<int>;
  return result;
}

Point<int>? parse(String s) {
  s = s.trim().toUpperCase();
  if (s.length < 2) return null;
  final c = s.codeUnitAt(0) - 65;
  int? r = int.tryParse(s.substring(1));
  if (r == null) return null;
  r--;
  return (c < 0 || c >= N || r < 0 || r >= N) ? null : Point(c, r);
}

bool ask(String q) {
  while (true) {
    stdout.write('$q (y/n): ');
    var a = stdin.readLineSync()?.trim().toLowerCase();
    if (a == 'y' || a == 'yes' || a == 'д' || a == 'да') return true;
    if (a == 'n' || a == 'no' || a == 'н' || a == 'нет') return false;
  }
}

void clearC() => stdout.write('\x1B[2J\x1B[H');

void randShips(Board b) {
  var r = Random();
  for (var s in SHIPS) {
    bool ok = false;
    while (!ok) {
      var p = Point(r.nextInt(N), r.nextInt(N));
      ok = b.place(p, r.nextBool(), s);
    }
  }
}

void manualShips(Player p) {
  p.own.printB(hide: false, t: '${p.name} — поле');
  for (var s in SHIPS) {
    while (true) {
      stdout.write('\n$s клеток. Коорд (A1): ');
      var inS = stdin.readLineSync();
      if (inS == null) continue;
      var c = parse(inS);
      if (c == null) continue;
      stdout.write('Ориент (h/v): ');
      var hv = stdin.readLineSync();
      bool h = hv?.toLowerCase().startsWith('h') ?? true;
      if (p.own.place(c, h, s)) {
        p.own.printB(hide: false);
        break;
      } else
        stdout.writeln('Нельзя. Повторите.');
    }
  }
}

void place(Player p) {
  stdout.writeln('\n=== ${p.name} ===');
  if (p.ai) return randShips(p.own);
  if (ask('Ручная расстановка?'))
    manualShips(p);
  else {
    randShips(p.own);
    p.own.printB(hide: false);
  }
}

String chr(Point<int> p) => '${String.fromCharCode(65 + p.x)}${p.y + 1}';

Future<void> turnHuman(Player c, Player o) async {
  while (true) {
    stdout.write('Коорд: ');
    var s = stdin.readLineSync();
    var p = parse(s ?? '');
    if (p == null) continue;
    var res = o.own.shoot(p);
    if (res == 'repeat') {
      stdout.writeln('Уже стреляли.');
      continue;
    }
    c.shots++;

    if (res == 'miss') {
      c.miss++;
      c.view.g[p.y][p.x] = Cell.m;
      gameLogController.add('Промах.');
    } else {
      c.hits++;
      c.view.g[p.y][p.x] = (res == 'sunk') ? Cell.x : Cell.h;
      gameLogController.add(res == 'sunk' ? 'Потоплен!' : 'Попадание!');
    }
    await Future.delayed(Duration(milliseconds: 300));
    break;
  }
}

Future<void> turnAI(Player a, Player o) async {
  stdout.write('Робот думает...');
  var p = await computeAiMove(a);
  if (a.pot.contains(p)) a.pot.remove(p);
  a.tried.add(p);
  await Future.delayed(Duration(milliseconds: 800));
  stdout.write('\r               \r');

  var res = o.own.shoot(p);
  a.shots++;
  
  if (res == 'miss') {
    a.miss++;
    a.view.g[p.y][p.x] = Cell.m;
    gameLogController.add('Робот промахнулся: ${chr(p)}.');
  } else if (res == 'hit') {
    a.hits++;
    a.view.g[p.y][p.x] = Cell.h;
    a.addPot(p);
    gameLogController.add('Робот попал: ${chr(p)}!');
  } else if (res == 'sunk') {
    a.hits++;
    a.view.g[p.y][p.x] = Cell.x;
    gameLogController.add('Робот потопил: ${chr(p)}!');
  }
}

int remainingShips(Board b) => b.ships.where((s) => !s.sunk).length;


Future<void> saveStatsToFileAsync(Player p1, Player p2, String winner) async {
  final dir = Directory('stats');
  if (!dir.existsSync()) dir.createSync();

  final now = DateTime.now();
  final date = '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year}';
  final fileName = 'stats/stats_${date.replaceAll('.', '-')}_${now.hour}${now.minute}${now.second}.txt';
  final file = File(fileName);

  final statsText = StringBuffer()
    ..writeln('=== Итоги игры Морской бой ===')
    ..writeln('Дата: $date')
    ..writeln('Победитель: $winner\n')
    ..writeln('${p1.name}:')
    ..writeln('  Осталось кораблей: ${remainingShips(p1.own)}/${p1.own.ships.length}')
    ..writeln('  Попаданий: ${p1.hits}, Промахов: ${p1.miss}, Всего выстрелов: ${p1.shots}\n')
    ..writeln('${p2.name}:')
    ..writeln('  Осталось кораблей: ${remainingShips(p2.own)}/${p2.own.ships.length}')
    ..writeln('  Попаданий: ${p2.hits}, Промахов: ${p2.miss}, Всего выстрелов: ${p2.shots}\n');

  await file.writeAsString(statsText.toString());
  gameLogController.add('Статистика записана в файл: ${file.path}');
}

Future<void> loop(Player p1, Player p2) async {
  var c = p1, o = p2;
  
  StreamSubscription<String> logSub = gameLogController.stream.listen((msg) {
    stdout.writeln('>> $msg');
  });

  while (true) {
    clearC();
    stdout.writeln('Ход: ${c.name}');
    c.view.printB(hide: false, t: 'Поле противника');
    c.own.printB(hide: false, t: 'Ваше поле');
    
    if (c.ai) {
      await turnAI(c, o);
    } else {
      await turnHuman(c, o);
    }

    if (o.own.allSunk()) {
      stdout.writeln('\n${c.name} победил!');
      stats(p1, p2);
      await saveStatsToFileAsync(p1, p2, c.name);
      break;
    }
    
    var t = c;
    c = o;
    o = t;
    
    if (!c.ai) { 
        stdout.write('Enter для смены хода...');
        stdin.readLineSync();
    } else {
        await Future.delayed(Duration(milliseconds: 500));
    }
  }
  
  await logSub.cancel();
}

void stats(Player a, Player b) {
  for (var p in [a, b]) {
    stdout.writeln('${p.name}: выстр=${p.shots}, поп=${p.hits}, пром=${p.miss}');
  }
}

Future<void> main() async {
  stdout.writeln('=== Морской бой ===');
  while (true) {
    stdout.writeln('1) Игрок против робота  2) Игрок против игрока');
    var m = stdin.readLineSync();
    if (m != '1' && m != '2') continue;
    var p1 = Player('Игрок 1');
    var p2 = (m == '1') ? Player('Робот', ai: true) : Player('Игрок 2');
    
    place(p1);
    if (!p2.ai) {
        stdout.writeln('Enter...');
        stdin.readLineSync();
    }
    place(p2);
    
    await loop(p1, p2);
    
    if (!ask('Сыграть снова?')) break;
  }
  
  await gameLogController.close();
}