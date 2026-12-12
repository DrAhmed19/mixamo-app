import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'api.dart';
import 'catalog.dart';
import 'theme.dart';
import 'update.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(statusBarColor: Colors.transparent, systemNavigationBarColor: C.surface));
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'مكتبة الأصول',
        theme: appTheme(),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

// ---------- rules ----------
const _inPlaceWords = ['walk', 'run', 'jog', 'sprint', 'strafe', 'crawl', 'sneak', 'swim', 'creep', 'march'];
String categoryOf(String n) {
  final s = n.toLowerCase();
  bool has(List<String> w) => w.any(s.contains);
  if (has(['death', 'dying', 'die', 'killed'])) return 'death';
  if (has(['hit', 'reaction', 'impact', 'stagger'])) return 'hit';
  if (has(['jump', 'fall', 'land', 'vault', 'roll', 'dodge'])) return 'jump';
  if (has(['shoot', 'fire', 'reload', 'aim', 'rifle', 'pistol', 'gun', 'grenade', 'throw'])) return 'shooting';
  if (has(['attack', 'slash', 'sword', 'punch', 'kick', 'block', 'stab', 'combo', 'strike', 'melee'])) return 'melee';
  if (has(['idle', 'stand', 'breath'])) return 'idle';
  if (has(['walk', 'run', 'jog', 'sprint', 'strafe', 'crawl', 'sneak', 'turn', 'crouch', 'swim'])) return 'locomotion';
  if (has(['dance', 'wave', 'cheer', 'talk', 'clap', 'salute', 'victory', 'laugh'])) return 'emote';
  return 'other';
}

bool autoInPlace(String n) => _inPlaceWords.any(n.toLowerCase().contains);
String safe(String s) => s.trim().replaceAll(RegExp(r'[^A-Za-z0-9\-]+'), '_').replaceAll(RegExp(r'_+'), '_');

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  int tab = 0;
  final catKey = GlobalKey<CatalogPageState>();
  late final WebViewController web;
  SharedPreferences? prefs;
  String token = '';
  String charId = '', charName = '';
  String version = '';

  final ghToken = TextEditingController();
  final ghOwner = TextEditingController(text: 'DrAhmed19');
  final ghRepo = TextEditingController(text: 'mixamo-library');
  bool savePhone = true;

  final game = TextEditingController(text: 'ironstorm');
  final query = TextEditingController();
  final folder = TextEditingController();
  List<Anim> results = [];
  final Set<String> picked = {};
  bool skin = false;
  int inPlaceMode = 0;
  bool busy = false;
  bool stop = false;
  final List<String> log = [];
  double progress = 0;

  List<dynamic> queue = [];
  bool qBusy = false;
  final List<String> qLog = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(C.bg)
      ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) => grabToken(silent: true)))
      ..setUserAgent('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36')
      ..loadRequest(Uri.parse('https://www.mixamo.com/'));
    Updater.currentVersion().then((v) => setState(() => version = v));
    SharedPreferences.getInstance().then((p) {
      prefs = p;
      setState(() {
        ghToken.text = p.getString('ghToken') ?? '';
        ghOwner.text = p.getString('ghOwner') ?? ghOwner.text;
        ghRepo.text = p.getString('ghRepo') ?? ghRepo.text;
        game.text = p.getString('game') ?? game.text;
        savePhone = p.getBool('savePhone') ?? true;
      });
      Future.delayed(const Duration(seconds: 2), () => runQueue(auto: true));
    });
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) Updater.check(context);
    });
  }

  DateTime _lastCheck = DateTime.now();
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && DateTime.now().difference(_lastCheck).inMinutes >= 2) {
      _lastCheck = DateTime.now();
      Updater.check(context);
      runQueue(auto: true);
    }
  }

  void say(String s) => setState(() => log.insert(0, s));
  void toast(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  GitHub get gh => GitHub(ghToken.text.trim(), ghOwner.text.trim(), ghRepo.text.trim());

  Future<void> shareToken() async {
    if (!gh.ok || token.isEmpty) return;
    try {
      final old = await gh.read('auth/mixamo_token.json');
      final b = Uint8List.fromList(utf8.encode(jsonEncode({
        'token': token,
        'character_id': charId,
        'character_name': charName,
        'saved_at': DateTime.now().toUtc().toIso8601String(),
      })));
      await gh.put('auth/mixamo_token.json', b, 'refresh session', sha: old?[1]);
    } catch (_) {}
  }

  Future<bool> grabToken({bool silent = false}) async {
    try {
      final r = await web.runJavaScriptReturningResult("localStorage.getItem('access_token') || ''");
      var t = r.toString();
      if (t.startsWith('"')) t = jsonDecode(t) as String;
      if (t.isEmpty || t == 'null') {
        if (!silent) toast('سجّل دخول بميكسامو أول');
        return false;
      }
      token = t;
      final c = await Mixamo(token).primaryCharacter();
      setState(() {
        charId = c[0];
        charName = c[1];
      });
      if (!silent) toast('تم الدخول ✅ الشخصية: $charName');
      shareToken();
      return true;
    } catch (e) {
      if (!silent) toast('$e');
      return false;
    }
  }

  Future<void> doSearch() async {
    FocusScope.of(context).unfocus();
    if (token.isEmpty && !await grabToken()) return;
    if (query.text.trim().isEmpty) return;
    setState(() => busy = true);
    try {
      final r = await Mixamo(token).search(query.text.trim());
      setState(() {
        results = r;
        picked
          ..clear()
          ..addAll(r.map((e) => e.id));
      });
      toast('لكيت ${r.length} حركة');
    } catch (e) {
      toast('$e');
    }
    setState(() => busy = false);
  }

  Future<File?> _localFile(String rel) async {
    Directory base;
    try {
      base = Directory('/storage/emulated/0/Download/Mixamo');
      await base.create(recursive: true);
    } catch (_) {
      base = Directory('${(await getExternalStorageDirectory())!.path}/Mixamo');
    }
    final f = File('${base.path}/$rel');
    await f.parent.create(recursive: true);
    return f;
  }

  Future<void> run(List<Anim> items, {String? forceFolder, bool? forceSkin, bool characterMode = false}) async {
    if (token.isEmpty && !await grabToken()) return;
    if (!gh.ok && !savePhone) {
      toast('فعّل الحفظ بالموبايل أو حط توكن GitHub');
      return;
    }
    await prefs?.setString('game', game.text.trim());
    setState(() {
      busy = true;
      stop = false;
      progress = 0;
    });
    final mx = Mixamo(token);
    final g = safe(game.text.isEmpty ? 'general' : game.text);

    Map<String, dynamic> manifest = {'files': {}};
    String? mSha;
    try {
      if (gh.ok) {
        final m = await gh.read('manifest.json');
        if (m != null) {
          manifest = jsonDecode(m[0]);
          mSha = m[1];
        }
      } else {
        manifest = jsonDecode(prefs?.getString('manifest') ?? '{"files":{}}');
      }
    } catch (e) {
      say('⚠️ $e');
      setState(() => busy = false);
      return;
    }
    final files = Map<String, dynamic>.from(manifest['files'] ?? {});
    manifest['files'] = files;

    int done = 0;
    for (final a in items) {
      if (stop) break;
      final cat = characterMode ? 'character' : (forceFolder?.trim().isNotEmpty == true ? safe(forceFolder!) : categoryOf(a.name));
      final useSkin = forceSkin ?? skin;
      final wantIp = inPlaceMode == 1 || (inPlaceMode == 0 && autoInPlace(a.name));
      final key = '$g|$charId|${a.id}|${useSkin ? 's' : 'n'}';
      if (files.values.any((v) => v['key'] == key)) {
        say('⏭️ موجود: ${a.name}');
        done++;
        setState(() => progress = done / items.length);
        continue;
      }
      final n = (files.keys.where((k) => k.startsWith('$g/$cat/')).length + 1).toString().padLeft(3, '0');
      final rel = characterMode ? '$g/character/${safe(charName)}.fbx' : '$g/$cat/${n}_${safe(a.desc.isNotEmpty ? a.desc : a.name)}.fbx';
      try {
        say('⬇️ ${a.name}…');
        Map<String, dynamic> r = {};
        Uint8List bytes = Uint8List(0);
        for (var attempt = 0; attempt < 2; attempt++) {
          try {
            r = await mx.export(animId: a.id, name: a.name, characterId: charId, skin: useSkin, wantInPlace: characterMode ? false : wantIp);
            bytes = r['bytes'] as Uint8List;
            final head = String.fromCharCodes(bytes.take(18));
            if (head != 'Kaydara FBX Binary' || bytes.length < 10000) throw 'ملف تالف';
            break;
          } catch (e) {
            if (attempt == 1 || '$e'.contains('انتهى')) rethrow;
            say('🔁 إعادة: ${a.name}');
            await Future.delayed(const Duration(seconds: 3));
          }
        }
        if (savePhone) {
          final f = await _localFile(rel);
          await f!.writeAsBytes(bytes);
        }
        if (gh.ok) await gh.put(rel, bytes, 'add $rel');
        files[rel] = {
          'key': key,
          'name': a.name,
          'mixamo_id': a.id,
          'character': charName,
          'character_id': charId,
          'skin': useSkin,
          'in_place': r['inPlace'],
          'fps': 30,
          'format': 'fbx7',
          'keyframe_reduction': false,
          'category': cat,
          'date': DateTime.now().toIso8601String(),
        };
        final mb = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)));
        if (gh.ok) mSha = await gh.put('manifest.json', mb, 'update manifest', sha: mSha);
        await prefs?.setString('manifest', utf8.decode(mb));
        say('✅ $rel');
      } catch (e) {
        say('❌ ${a.name}: $e');
        if ('$e'.contains('انتهى')) break;
      }
      done++;
      setState(() => progress = done / items.length);
      await Future.delayed(const Duration(milliseconds: 1200));
    }
    setState(() => busy = false);
    say(stop ? '⏹️ توقف' : '🏁 خلص');
  }

  Future<void> downloadCharacter() async {
    if (token.isEmpty && !await grabToken()) return;
    try {
      final r = await Mixamo(token).search('t-pose', maxPages: 1);
      final t = r.firstWhere((e) => e.name.toLowerCase().contains('t-pose'), orElse: () => r.first);
      await run([t], forceSkin: true, characterMode: true);
    } catch (e) {
      toast('$e');
    }
  }

  Future<void> saveDebug(String name, String body) async {
    try {
      final b = Uint8List.fromList(utf8.encode(body.length > 400000 ? body.substring(0, 400000) : body));
      final old = await gh.read('_inbox/_debug/$name.html');
      await gh.put('_inbox/_debug/$name.html', b, 'debug page', sha: old?[1]);
    } catch (_) {}
  }

  Future<Map<String, Uint8List>> itchDownload(String page, String match, String dbg) async {
    page = page.replaceAll(RegExp(r'/+$'), '');
    final ua = {'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131 Mobile Safari/537.36'};
    final jar = <String, String>{};
    void keep(http.Response r) {
      final c = r.headers['set-cookie'];
      if (c == null) return;
      for (final m in RegExp(r'(?:^|,\s*)([A-Za-z0-9_]+)=([^;,]*)').allMatches(c)) {
        final k = m.group(1)!;
        if (['expires', 'path', 'domain', 'max-age', 'samesite'].contains(k.toLowerCase())) continue;
        jar[k] = m.group(2)!;
      }
    }

    String cookies() => jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
    // 1) game page -> csrf token + cookies
    var r = await http.get(Uri.parse(page), headers: ua);
    keep(r);
    var csrf0 = RegExp(r'''name=["']csrf_token["'] value=["']([^"']+)["']''').firstMatch(r.body)?.group(1) ?? '';
    // 2) ask itch for the free download link (what the "No thanks, just take me to the downloads" button does)
    var dl = '';
    final du = await http.post(Uri.parse('$page/download_url'),
        headers: {...ua, 'Cookie': cookies(), 'X-Requested-With': 'XMLHttpRequest', 'Referer': '$page/purchase'}, body: {'csrf_token': csrf0});
    keep(du);
    try {
      dl = '${(jsonDecode(du.body) as Map)['url'] ?? ''}';
    } catch (_) {}
    if (dl.isEmpty) {
      r = await http.get(Uri.parse('$page/purchase'), headers: {...ua, 'Cookie': cookies()});
      keep(r);
      dl = RegExp(r'''href=["']([^"']+/download/[^"']+)["']''').firstMatch(r.body)?.group(1) ?? '';
    }
    if (dl.isEmpty) {
      await saveDebug('${dbg}_downloadurl', 'STATUS ${du.statusCode}\n${du.body}\n\n----GAME PAGE----\n${r.body}');
      throw 'itch: ما لكيت رابط التنزيل المجاني (انرفعت الصفحة للفحص)';
    }
    final dlUrl = Uri.parse(page).resolve(dl.replaceAll('&amp;', '&'));
    r = await http.get(dlUrl, headers: {...ua, 'Cookie': cookies()});
    keep(r);
    final csrf = RegExp(r'''name=["']csrf_token["'] value=["']([^"']+)["']''').firstMatch(r.body)?.group(1) ?? '';
    final rawDl = dl.replaceAll('&amp;', '&');
    final key = Uri.decodeComponent(rawDl.substring(rawDl.indexOf('/download/') + 10).split('?').first);
    final ups = RegExp(r'data-upload_id="(\d+)"[\s\S]*?class="upload_name"[\s\S]*?title="([^"]+)"').allMatches(r.body).toList();
    if (ups.isEmpty) {
      await saveDebug('${dbg}_download', r.body);
      throw 'itch: ما لكيت ملفات (انرفعت الصفحة للفحص)';
    }
    final out = <String, Uint8List>{};
    final diag = StringBuffer('csrf=${csrf.isNotEmpty} key=$key uploads=${ups.length}\n');
    var list = ups.where((u) => match.isEmpty || u.group(2)!.toLowerCase().contains(match.toLowerCase())).toList();
    if (list.isEmpty) list = ups;
    for (final u in list) {
      final id = u.group(1)!, name = u.group(2)!;
      final pr = await http.post(Uri.parse('$page/file/$id?source=game_download&key=${Uri.encodeQueryComponent(key)}'),
          headers: {...ua, 'Cookie': cookies(), 'X-Requested-With': 'XMLHttpRequest', 'Referer': dlUrl.toString()}, body: {'csrf_token': csrf});
      diag.writeln('upload $id "$name" -> ${pr.statusCode} ${pr.body.length > 300 ? pr.body.substring(0, 300) : pr.body}');
      if (pr.statusCode >= 400) continue;
      String? link;
      try {
        link = (jsonDecode(pr.body) as Map)['url']?.toString();
      } catch (_) {}
      if (link == null) continue;
      final f = await http.get(Uri.parse(link), headers: ua);
      diag.writeln('  file -> ${f.statusCode} ${f.bodyBytes.length} bytes');
      if (f.statusCode < 400 && f.bodyBytes.length < 90 * 1024 * 1024) out[name] = f.bodyBytes;
    }
    if (out.isEmpty) await saveDebug('${dbg}_files', '$diag\n----PAGE----\n${r.body}');
    return out;
  }

  /// Public Google Drive folder: list recursively (skipping Blend/OBJ/source folders) and upload each file.
  Future<int> driveDownload(String url, String dest) async {
    final ua = {'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131 Mobile Safari/537.36'};
    final root = RegExp(r'folders/([A-Za-z0-9_-]+)').firstMatch(url)!.group(1)!;
    const skip = ['blend', 'blends', 'obj', 'source', 'sources'];
    final todo = <List<String>>[[root, '']];
    var n = 0;
    final errors = <String>[];
    while (todo.isNotEmpty) {
      final cur = todo.removeAt(0);
      final r = await http.get(Uri.parse('https://drive.google.com/embeddedfolderview?id=${cur[0]}'), headers: ua);
      if (r.statusCode >= 400) throw 'Drive ${r.statusCode}';
      for (final m in RegExp(r'<a href="https://drive\.google\.com/(file/d|drive/folders)/([A-Za-z0-9_-]+)[^"]*"[\s\S]*?flip-entry-title">([^<]*)</div>').allMatches(r.body)) {
        final kind = m.group(1)!, id = m.group(2)!;
        final name = m.group(3)!.replaceAll('&amp;', '&').replaceAll('&#39;', "'").trim();
        final path = cur[1].isEmpty ? name : '${cur[1]}/$name';
        if (kind == 'drive/folders') {
          if (!skip.contains(name.toLowerCase())) todo.add([id, path]);
          continue;
        }
        if (name.toLowerCase().endsWith('.blend') || name.toLowerCase().endsWith('.obj') || name.toLowerCase().endsWith('.mtl')) continue;
        setState(() => qLog.insert(0, '⬇️ $path'));
        final f = await http.get(Uri.parse('https://drive.usercontent.google.com/download?id=$id&export=download&confirm=t'), headers: ua);
        if (f.statusCode >= 400 || (f.headers['content-type'] ?? '').contains('text/html')) {
          errors.add(name);
          continue;
        }
        final sub = path.contains('/') ? '/${path.substring(0, path.lastIndexOf('/'))}' : '';
        await gh.putStream('$dest$sub', name, Stream.value(f.bodyBytes));
        n++;
        setState(() => qLog.insert(0, '✅ $path'));
      }
    }
    if (n == 0) throw errors.isEmpty ? 'المجلد فارغ' : 'Drive رفض التنزيل (حاول بعدين)';
    return n;
  }

  Future<void> runQueue({bool auto = false}) async {
    if (!gh.ok || qBusy) return;
    setState(() => qBusy = true);
    try {
      final q = await gh.read('_queue/queue.json');
      if (q == null) {
        setState(() => qBusy = false);
        return;
      }
      final data = jsonDecode(q[0]);
      String? sha = q[1];
      queue = (data['items'] as List?) ?? [];
      setState(() {});
      Future<void> saveQ() async {
        sha = await gh.put('_queue/queue.json', Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(data))), 'queue update', sha: sha);
      }

      for (final it in queue) {
        if (it['status'] != 'pending' || it['method'] == 'manual') continue;
        final dbg = 'item${it['id']}';
        setState(() {
          it['status'] = 'working';
          qLog.insert(0, '⬇️ ${it['name'] ?? it['url']}');
        });
        try {
          var url = '${it['url']}';
          final got = <String, Uint8List>{};
          if (url.contains('drive.google.com/drive/folders/')) {
            await driveDownload(url, '${it['dest']}');
          } else if (url.contains('.itch.io/')) {
            got.addAll(await itchDownload(url, '${it['match'] ?? ''}', dbg));
            if (got.isEmpty) throw 'ما لكيت ملفات مجانية';
          } else {
            final ua = {'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131 Mobile Safari/537.36'};
            var r = await http.get(Uri.parse(url), headers: ua);
            if ((r.headers['content-type'] ?? '').contains('text/html') && url.contains('opengameart.org')) {
              final zips = RegExp(r'https://opengameart\.org/sites/default/files/[^"\s]+\.zip').allMatches(r.body).map((m) => m.group(0)!).toSet();
              if (zips.isEmpty) throw 'ما لكيت ملفات zip';
              for (final z in zips) {
                final zr = await http.get(Uri.parse(z), headers: ua);
                if (zr.statusCode < 400) got[Uri.decodeComponent(Uri.parse(z).pathSegments.last)] = zr.bodyBytes;
              }
              r = http.Response('', 200);
              url = '';
            } else if ((r.headers['content-type'] ?? '').contains('text/html')) {
              final m = RegExp(r'''href=["']([^"']+\.(?:zip|glb|fbx|ogg|wav|mp3|png|ttf)(?:\?[^"']*)?)["']''', caseSensitive: false).firstMatch(r.body);
              if (m == null) {
                await saveDebug(dbg, r.body);
                throw 'الصفحة ما بيها ملف مباشر (انرفعت للفحص)';
              }
              url = Uri.parse(url).resolve(m.group(1)!.replaceAll('&amp;', '&')).toString();
              r = await http.get(Uri.parse(url), headers: ua);
            }
            if (r.statusCode >= 400) throw 'HTTP ${r.statusCode}';
            if (url.isNotEmpty) {
            var fname = Uri.decodeComponent(Uri.parse(url).pathSegments.last);
            if (fname.isEmpty) fname = 'file.bin';
            got[fname] = r.bodyBytes;
            }
          }
          for (final f in got.entries) {
            await gh.putStream('${it['dest']}', f.key, Stream.value(f.value));
            setState(() => qLog.insert(0, '✅ ${f.key}'));
          }
          it['status'] = 'done';
          it.remove('error');
          it['file'] = 'inbox:${it['dest']}/';
        } catch (e) {
          it['status'] = 'failed';
          it['error'] = '$e';
          setState(() => qLog.insert(0, '❌ ${it['name'] ?? ''}: $e'));
        }
        await saveQ();
        setState(() {});
      }
    } catch (e) {
      if (!auto) toast('$e');
    }
    setState(() => qBusy = false);
  }

  // ---------- UI ----------
  @override
  Widget build(BuildContext context) {
    final pages = [CatalogPage(key: catKey, gh: () => gh, onQueued: () => runQueue()), loginPage(), searchPage(), queuePage(), settingsPage()];
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          header(),
          Expanded(child: IndexedStack(index: tab, children: pages)),
        ]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        height: 70,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view_rounded), label: 'المكتبات'),
          NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'الحساب'),
          NavigationDestination(icon: Icon(Icons.motion_photos_on_outlined), selectedIcon: Icon(Icons.motion_photos_on_rounded), label: 'الحركات'),
          NavigationDestination(icon: Icon(Icons.inbox_outlined), selectedIcon: Icon(Icons.inbox_rounded), label: 'الطلبات'),
          NavigationDestination(icon: Icon(Icons.tune_rounded), label: 'الإعدادات'),
        ],
      ),
    );
  }

  Widget header() => Container(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        decoration: const BoxDecoration(color: C.surface, border: Border(bottom: BorderSide(color: C.line))),
        child: Row(children: [
          Container(
            width: 40, height: 40,
            decoration: BoxDecoration(gradient: C.grad, borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.view_in_ar_rounded, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('مكتبة الأصول', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text('ميكسامو • GitHub • Claude', style: TextStyle(fontSize: 12, color: C.sub)),
            ]),
          ),
          charName.isEmpty ? const Pill('غير مسجّل', color: C.amber, icon: Icons.circle) : Pill(charName, color: C.green, icon: Icons.circle),
        ]),
      );

  Widget loginPage() => Column(children: [
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: C.line)),
            child: WebViewWidget(controller: web),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: GradButton(
                label: charName.isEmpty ? 'سجّلت دخول ← ابدأ' : 'متصل كـ $charName ← الحركات',
                icon: Icons.check_circle_rounded,
                onTap: () async {
                  if (charName.isNotEmpty || await grabToken()) setState(() => tab = 2);
                },
              ),
            ),
            const SizedBox(width: 10),
            IconButton.filledTonal(onPressed: () => web.reload(), icon: const Icon(Icons.refresh_rounded)),
          ]),
        ),
      ]);

  Widget searchPage() {
    final sel = results.where((e) => picked.contains(e.id)).toList();
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: GlassCard(
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(children: [
            Row(children: [
              Expanded(child: TextField(controller: game, decoration: const InputDecoration(labelText: 'اللعبة', prefixIcon: Icon(Icons.sports_esports_rounded)))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: folder, decoration: const InputDecoration(labelText: 'مجلد يدوي', prefixIcon: Icon(Icons.folder_rounded)))),
            ]),
            const SizedBox(height: 10),
            TextField(
              controller: query,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => doSearch(),
              decoration: InputDecoration(
                hintText: 'ابحث: sword, rifle walk, death…',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: busy && results.isEmpty
                    ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                    : IconButton(icon: const Icon(Icons.arrow_back_rounded, color: C.cyan), onPressed: busy ? null : doSearch),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilterChip(label: const Text('With Skin'), selected: skin, onSelected: (v) => setState(() => skin = v), selectedColor: C.violet.withValues(alpha: 0.3)),
              SegmentedButton<int>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: 0, label: Text('In Place تلقائي')),
                  ButtonSegment(value: 1, label: Text('دائماً')),
                  ButtonSegment(value: 2, label: Text('أبداً')),
                ],
                selected: {inPlaceMode},
                onSelectionChanged: (s) => setState(() => inPlaceMode = s.first),
              ),
              ActionChip(avatar: const Icon(Icons.accessibility_new_rounded, size: 18), label: const Text('نزّل الشخصية'), onPressed: busy ? null : downloadCharacter),
            ]),
          ]),
        ),
      ),
      if (results.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(children: [
              Text('${results.length} نتيجة • مختار ${sel.length}', style: const TextStyle(color: C.sub)),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => picked.length == results.length ? picked.clear() : picked.addAll(results.map((e) => e.id))),
                child: Text(picked.length == results.length ? 'إلغاء الكل' : 'اختر الكل'),
              ),
            ]),
          ),
        ),
      SliverList.builder(
        itemCount: results.length,
        itemBuilder: (c, i) {
          final a = results[i];
          final on = picked.contains(a.id);
          final ip = inPlaceMode == 1 || (inPlaceMode == 0 && autoInPlace(a.name));
          return GestureDetector(
            onTap: () => setState(() => on ? picked.remove(a.id) : picked.add(a.id)),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: on ? C.violet.withValues(alpha: 0.12) : C.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: on ? C.violet.withValues(alpha: 0.6) : C.line),
              ),
              child: Row(children: [
                Icon(on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: on ? C.violet : C.sub),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.desc.isNotEmpty ? a.desc : a.name, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, children: [
                      Pill(folder.text.trim().isEmpty ? categoryOf(a.name) : folder.text.trim(), color: C.cyan),
                      if (ip) const Pill('In Place', color: C.green),
                    ]),
                  ]),
                ),
              ]),
            ),
          );
        },
      ),
      if (results.isEmpty && log.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(40),
            child: Column(children: [
              Icon(Icons.motion_photos_on_rounded, size: 56, color: C.line),
              SizedBox(height: 10),
              Text('ابحث عن حركة حتى تطلع النتائج هنا', style: TextStyle(color: C.sub)),
            ]),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(children: [
            if (busy && progress > 0) ...[
              ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: progress, minHeight: 8, backgroundColor: C.line, color: C.cyan)),
              const SizedBox(height: 10),
            ],
            busy && progress > 0
                ? OutlinedButton.icon(onPressed: () => setState(() => stop = true), icon: const Icon(Icons.stop_rounded), label: const Text('إيقاف'))
                : GradButton(label: 'نزّل ${sel.length} حركة', icon: Icons.download_rounded, onTap: sel.isEmpty ? null : () => run(sel, forceFolder: folder.text)),
          ]),
        ),
      ),
      if (log.isNotEmpty) SliverToBoxAdapter(child: logBox(log)),
      const SliverToBoxAdapter(child: SizedBox(height: 20)),
    ]);
  }

  Widget logBox(List<String> lines) => GlassCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [Icon(Icons.receipt_long_rounded, size: 18, color: C.sub), SizedBox(width: 6), Text('السجل', style: TextStyle(color: C.sub, fontWeight: FontWeight.w700))]),
          const SizedBox(height: 8),
          ...lines.take(60).map((e) => Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(e, style: const TextStyle(fontSize: 12.5, height: 1.3)))),
        ]),
      );

  Widget queuePage() {
    final counts = {for (final s in ['pending', 'done', 'moved', 'failed']) s: queue.where((i) => i['status'] == s).length};
    return ListView(children: [
      const SectionTitle('الطلبات', sub: 'ملفات Claude ما يوصلها من سيرفره. التطبيق ينزّلها من نتك ويرفعها للمستودع، وتشتغل وحدها كل ما تفتح التطبيق.'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          stat('بالانتظار', counts['pending']!, C.amber),
          stat('نزلت', counts['done']! + counts['moved']!, C.green),
          stat('فشلت', counts['failed']!, C.red),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: GradButton(label: qBusy ? 'جاري التنزيل…' : 'نزّل الطلبات الآن', icon: Icons.sync_rounded, busy: qBusy, onTap: () => runQueue()),
      ),
      ...queue.map<Widget>((it) {
        final st = '${it['status']}';
        final col = st == 'done' || st == 'moved' || st == 'uploaded' ? C.green : st == 'failed' ? C.red : st == 'working' ? C.cyan : C.amber;
        final label = {'uploaded': 'انرفع', 'done': 'نزل', 'moved': 'بالمكتبة', 'failed': 'فشل', 'working': 'يشتغل', 'pending': 'بالانتظار'}[st] ?? st;
        return GlassCard(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 40, height: 40,
              decoration: BoxDecoration(color: col.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
              child: Icon(st == 'failed' ? Icons.error_outline_rounded : st == 'pending' ? Icons.schedule_rounded : Icons.check_rounded, color: col),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${it['name'] ?? it['url']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('${it['dest']}', textDirection: TextDirection.ltr, style: const TextStyle(color: C.sub, fontSize: 12)),
                if (it['error'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${it['error']}', style: const TextStyle(color: C.red, fontSize: 12.5))),
                if (it['note'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${it['note']}', style: const TextStyle(color: C.sub, fontSize: 12.5))),
              ]),
            ),
            Pill(label, color: col),
          ]),
        );
      }),
      if (qLog.isNotEmpty) logBox(qLog),
      const SizedBox(height: 20),
    ]);
  }

  Widget stat(String t, int n, Color c) => Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.line)),
          child: Column(children: [
            Text('$n', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: c)),
            Text(t, style: const TextStyle(color: C.sub, fontSize: 12.5)),
          ]),
        ),
      );

  Widget settingsPage() => ListView(children: [
        const SectionTitle('الإعدادات'),
        GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [Icon(Icons.hub_rounded, color: C.violet), SizedBox(width: 8), Text('ربط GitHub', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))]),
            const SizedBox(height: 4),
            const Text('حتى Claude يوصل الملفات', style: TextStyle(color: C.sub, fontSize: 13)),
            const SizedBox(height: 14),
            TextField(controller: ghToken, obscureText: true, decoration: const InputDecoration(labelText: 'GitHub Token', prefixIcon: Icon(Icons.key_rounded))),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: ghOwner, decoration: const InputDecoration(labelText: 'الحساب'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: ghRepo, decoration: const InputDecoration(labelText: 'المستودع'))),
            ]),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('احفظ نسخة بالموبايل'),
              subtitle: const Text('Download/Mixamo', style: TextStyle(color: C.sub)),
              value: savePhone,
              onChanged: (v) => setState(() => savePhone = v),
            ),
            const SizedBox(height: 6),
            GradButton(
              label: 'حفظ وفحص',
              icon: Icons.verified_rounded,
              onTap: () async {
                await prefs?.setString('ghToken', ghToken.text.trim());
                await prefs?.setString('ghOwner', ghOwner.text.trim());
                await prefs?.setString('ghRepo', ghRepo.text.trim());
                await prefs?.setBool('savePhone', savePhone);
                try {
                  if (gh.ok) await gh.read('manifest.json');
                  toast('انحفظ ✅ الاتصال سليم');
                } catch (e) {
                  toast('$e');
                }
              },
            ),
          ]),
        ),
        GlassCard(
          child: Row(children: [
            const Icon(Icons.system_update_rounded, color: C.cyan),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('التحديثات', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text('الإصدار الحالي: $version', style: const TextStyle(color: C.sub, fontSize: 13)),
              ]),
            ),
            FilledButton.tonal(onPressed: () => Updater.check(context, silent: false), child: const Text('تحقق')),
          ]),
        ),
        const GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(Icons.info_outline_rounded, color: C.sub), SizedBox(width: 8), Text('إعدادات التنزيل الثابتة', style: TextStyle(fontWeight: FontWeight.w700))]),
            SizedBox(height: 8),
            Text('FBX Binary • 30 FPS • بدون Keyframe Reduction • نفس الشخصية لكل الحركات • In Place تلقائي للمشي والركض', style: TextStyle(color: C.sub, fontSize: 13, height: 1.5)),
          ]),
        ),
      ]);
}
