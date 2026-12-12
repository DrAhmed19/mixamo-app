import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:http/http.dart' as http;
import 'api.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'ميكسامو',
        theme: ThemeData(colorSchemeSeed: Colors.deepOrange, useMaterial3: true, brightness: Brightness.dark),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

// ---------- rules ----------
const _inPlaceWords = ['walk', 'run', 'jog', 'sprint', 'strafe', 'crawl', 'sneak', 'swim', 'creep', 'march', 'injured walk'];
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

class _HomeState extends State<Home> {
  int tab = 0;
  late final WebViewController web;
  SharedPreferences? prefs;
  String token = '';
  String charId = '', charName = '';

  // settings
  final ghToken = TextEditingController();
  final ghOwner = TextEditingController(text: 'DrAhmed19');
  final ghRepo = TextEditingController(text: 'mixamo-library');
  bool savePhone = true;

  // search
  final game = TextEditingController(text: 'ironstorm');
  final query = TextEditingController();
  final folder = TextEditingController();
  List<Anim> results = [];
  final Set<String> picked = {};
  bool skin = false;
  int inPlaceMode = 0; // 0 auto, 1 always, 2 never
  bool busy = false;
  bool stop = false;
  final List<String> log = [];
  double progress = 0;

  @override
  void initState() {
    super.initState();
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) => grabToken(silent: true)))
      ..setUserAgent('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36')
      ..loadRequest(Uri.parse('https://www.mixamo.com/'));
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
  }

  void say(String s) {
    setState(() => log.insert(0, s));
  }

  void toast(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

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
        if (silent) return false;
        toast('ما لكيت تسجيل دخول — سجّل دخول بميكسامو أول');
        return false;
      }
      token = t;
      final c = await Mixamo(token).primaryCharacter();
      setState(() {
        charId = c[0];
        charName = c[1];
      });
      if (!silent) toast('تم ✅ الشخصية: $charName');
      shareToken();
      return true;
    } catch (e) {
      if (!silent) toast('$e');
      return false;
    }
  }

  Future<void> doSearch() async {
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
      toast('${r.length} حركة');
    } catch (e) {
      toast('$e');
    }
    setState(() => busy = false);
  }

  GitHub get gh => GitHub(ghToken.text.trim(), ghOwner.text.trim(), ghRepo.text.trim());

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

    // manifest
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
            r = await mx.export(
                animId: a.id, name: a.name, characterId: charId, skin: useSkin, wantInPlace: characterMode ? false : wantIp);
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
        // save manifest each time (resumable)
        final mb = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)));
        if (gh.ok) {
          mSha = await gh.put('manifest.json', mb, 'update manifest', sha: mSha);
        }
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

  // ---------- UI ----------
  @override
  Widget build(BuildContext context) {
    final pages = [loginPage(), searchPage(), queuePage(), settingsPage()];
    return Scaffold(
      appBar: AppBar(
        title: Text(charName.isEmpty ? 'ميكسامو' : 'ميكسامو • $charName'),
        actions: [if (tab == 0) IconButton(icon: const Icon(Icons.refresh), onPressed: () => web.reload())],
      ),
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.login), label: 'الدخول'),
          NavigationDestination(icon: Icon(Icons.download), label: 'التنزيل'),
          NavigationDestination(icon: Icon(Icons.inbox), label: 'الطلبات'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'الإعدادات'),
        ],
      ),
    );
  }

  Widget loginPage() => Column(children: [
        Expanded(child: WebViewWidget(controller: web)),
        Padding(
          padding: const EdgeInsets.all(8),
          child: FilledButton.icon(
            icon: const Icon(Icons.check),
            label: const Text('سجّلت دخول ← ابدأ'),
            onPressed: () async {
              if (await grabToken()) setState(() => tab = 1);
            },
          ),
        ),
      ]);

  Widget searchPage() {
    final sel = results.where((e) => picked.contains(e.id)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
        child: Row(children: [
          Expanded(child: TextField(controller: game, decoration: const InputDecoration(labelText: 'اللعبة (مجلد)', isDense: true))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: folder, decoration: const InputDecoration(labelText: 'مجلد يدوي (اختياري)', isDense: true))),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          Expanded(
              child: TextField(
                  controller: query,
                  textDirection: TextDirection.ltr,
                  onSubmitted: (_) => doSearch(),
                  decoration: const InputDecoration(labelText: 'ابحث (مثلاً sword, walk)', isDense: true))),
          IconButton.filled(onPressed: busy ? null : doSearch, icon: const Icon(Icons.search)),
        ]),
      ),
      Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        FilterChip(label: const Text('With Skin'), selected: skin, onSelected: (v) => setState(() => skin = v)),
        DropdownButton<int>(
          value: inPlaceMode,
          items: const [
            DropdownMenuItem(value: 0, child: Text('In Place: تلقائي')),
            DropdownMenuItem(value: 1, child: Text('In Place: دائماً')),
            DropdownMenuItem(value: 2, child: Text('In Place: أبداً')),
          ],
          onChanged: (v) => setState(() => inPlaceMode = v!),
        ),
        TextButton(
            onPressed: () => setState(() => picked.length == results.length
                ? picked.clear()
                : picked.addAll(results.map((e) => e.id))),
            child: Text(picked.length == results.length && results.isNotEmpty ? 'إلغاء الكل' : 'اختر الكل')),
        OutlinedButton.icon(
            onPressed: busy ? null : downloadCharacter,
            icon: const Icon(Icons.person),
            label: const Text('نزّل الشخصية')),
      ]),
      if (busy) LinearProgressIndicator(value: progress == 0 ? null : progress),
      Expanded(
        flex: 3,
        child: ListView.builder(
          itemCount: results.length,
          itemBuilder: (c, i) {
            final a = results[i];
            final ip = inPlaceMode == 1 || (inPlaceMode == 0 && autoInPlace(a.name));
            return CheckboxListTile(
              dense: true,
              value: picked.contains(a.id),
              onChanged: (v) => setState(() => v! ? picked.add(a.id) : picked.remove(a.id)),
              title: Text(a.name, textDirection: TextDirection.ltr, textAlign: TextAlign.right),
              subtitle: Text('${folder.text.trim().isEmpty ? categoryOf(a.name) : folder.text}${ip ? ' • In Place' : ''}'),
            );
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(8),
        child: busy
            ? FilledButton.tonalIcon(onPressed: () => setState(() => stop = true), icon: const Icon(Icons.stop), label: const Text('إيقاف'))
            : FilledButton.icon(
                onPressed: sel.isEmpty ? null : () => run(sel, forceFolder: folder.text),
                icon: const Icon(Icons.download),
                label: Text('نزّل ${sel.length} حركة')),
      ),
      Expanded(
        flex: 2,
        child: Container(
          color: Colors.black26,
          child: ListView(padding: const EdgeInsets.all(8), children: log.map((e) => Text(e, style: const TextStyle(fontSize: 12))).toList()),
        ),
      ),
    ]);
  }

  // ---------- queue: files Claude can't reach, downloaded from the phone ----------
  List<dynamic> queue = [];
  bool qBusy = false;
  final List<String> qLog = [];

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
      for (final it in queue) {
        if (it['status'] != 'pending') continue;
        setState(() => qLog.insert(0, '⬇️ ${it['name'] ?? it['url']}'));
        try {
          var url = '${it['url']}';
          if (url.contains('.itch.io/')) {
            final got = await itchDownload(url, '${it['match'] ?? ''}');
            for (final f in got.entries) {
              if (f.value.length > 90 * 1024 * 1024) throw 'الملف أكبر من 90MB';
              await gh.put('_inbox/${it['dest']}/${f.key}', f.value, 'inbox: ${f.key}');
              setState(() => qLog.insert(0, '✅ ${f.key}'));
            }
            if (got.isEmpty) throw 'ما لكيت ملفات مجانية';
            it['status'] = 'done';
            it['file'] = '_inbox/${it['dest']}/';
            sha = await gh.put('_queue/queue.json',
                Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(data))), 'queue update', sha: sha);
            setState(() {});
            continue;
          }
          var r = await http.get(Uri.parse(url), headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 14) Chrome/131 Mobile'});
          final ct = r.headers['content-type'] ?? '';
          if (r.statusCode >= 400) throw 'HTTP ${r.statusCode}';
          if (ct.contains('text/html')) {
            // page: take the first downloadable file link in it
            final m = RegExp(r'href="([^"]+\.(?:zip|glb|fbx|ogg|wav|mp3|png|ttf))"', caseSensitive: false).firstMatch(r.body);
            if (m == null) throw 'الصفحة ما بيها ملف مباشر';
            url = Uri.parse(url).resolve(m.group(1)!.replaceAll('&amp;', '&')).toString();
            r = await http.get(Uri.parse(url), headers: {'User-Agent': 'Mozilla/5.0'});
            if (r.statusCode >= 400) throw 'HTTP ${r.statusCode}';
          }
          final bytes = r.bodyBytes;
          if (bytes.length > 90 * 1024 * 1024) throw 'الملف أكبر من 90MB';
          var fname = Uri.decodeComponent(Uri.parse(url).pathSegments.last);
          if (fname.isEmpty) fname = 'file.bin';
          await gh.put('_inbox/${it['dest']}/$fname', Uint8List.fromList(bytes), 'inbox: $fname');
          it['status'] = 'done';
          it['file'] = '_inbox/${it['dest']}/$fname';
          setState(() => qLog.insert(0, '✅ $fname'));
        } catch (e) {
          it['status'] = 'failed';
          it['error'] = '$e';
          setState(() => qLog.insert(0, '❌ ${it['name'] ?? ''}: $e'));
        }
        sha = await gh.put('_queue/queue.json',
            Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(data))), 'queue update', sha: sha);
        setState(() {});
      }
    } catch (e) {
      if (!auto) toast('$e');
    }
    setState(() => qBusy = false);
  }

  /// itch.io free ("name your price") downloads: purchase page -> download page -> file links
  Future<Map<String, Uint8List>> itchDownload(String page, String match) async {
    page = page.replaceAll(RegExp(r'/+$'), '');
    final ua = {'User-Agent': 'Mozilla/5.0 (Linux; Android 14) Chrome/131 Mobile'};
    String cookies = '';
    void keep(http.Response r) {
      final c = r.headers['set-cookie'];
      if (c != null) {
        final parts = RegExp(r'(?:^|,\s*)([A-Za-z0-9_]+=[^;,]*)').allMatches(c).map((m) => m.group(1)!).where((x) => !x.startsWith('expires') && !x.startsWith('path') && !x.startsWith('domain'));
        cookies = [cookies, ...parts].where((x) => x.isNotEmpty).join('; ');
      }
    }
    var r = await http.get(Uri.parse('$page/purchase'), headers: ua);
    keep(r);
    final dl = RegExp(r'href="([^"]+/download/[^"]+)"').firstMatch(r.body)?.group(1);
    if (dl == null) throw 'itch: ما لكيت رابط التنزيل المجاني';
    r = await http.get(Uri.parse(dl.replaceAll('&amp;', '&')), headers: {...ua, 'Cookie': cookies});
    keep(r);
    final csrf = RegExp(r'name="csrf_token" value="([^"]+)"').firstMatch(r.body)?.group(1) ?? '';
    final key = Uri.parse(dl).pathSegments.last;
    final ups = RegExp(r'data-upload_id="(\d+)"[\s\S]*?class="upload_name"[\s\S]*?title="([^"]+)"').allMatches(r.body);
    final out = <String, Uint8List>{};
    for (final u in ups) {
      final id = u.group(1)!, name = u.group(2)!;
      if (match.isNotEmpty && !name.toLowerCase().contains(match.toLowerCase())) continue;
      final pr = await http.post(Uri.parse('$page/file/$id?source=game_download&key=$key'),
          headers: {...ua, 'Cookie': cookies, 'X-Requested-With': 'XMLHttpRequest'}, body: {'csrf_token': csrf});
      if (pr.statusCode >= 400) continue;
      final link = (jsonDecode(pr.body) as Map)['url'];
      if (link == null) continue;
      final f = await http.get(Uri.parse('$link'), headers: ua);
      if (f.statusCode < 400) out[name] = f.bodyBytes;
    }
    return out;
  }

  Widget queuePage() => Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text('ملفات Claude ما يكدر يوصلها من سيرفره، التطبيق ينزّلها من نتك ويرفعها للمستودع. تشتغل وحدها كل ما تفتح التطبيق.',
              style: const TextStyle(fontSize: 13, color: Colors.white70)),
        ),
        FilledButton.icon(
            onPressed: qBusy ? null : () => runQueue(),
            icon: const Icon(Icons.sync),
            label: Text(qBusy ? 'جاري التنزيل…' : 'نزّل الطلبات الآن')),
        if (qBusy) const LinearProgressIndicator(),
        Expanded(
          child: ListView(
              children: queue
                  .map<Widget>((it) => ListTile(
                        dense: true,
                        leading: Icon(it['status'] == 'done'
                            ? Icons.check_circle
                            : it['status'] == 'failed'
                                ? Icons.error
                                : Icons.schedule),
                        title: Text('${it['name'] ?? it['url']}'),
                        subtitle: Text('${it['dest']}${it['error'] != null ? ' • ${it['error']}' : ''}'),
                      ))
                  .toList()),
        ),
        SizedBox(
            height: 110,
            child: Container(
                color: Colors.black26,
                child: ListView(padding: const EdgeInsets.all(8), children: qLog.map((e) => Text(e, style: const TextStyle(fontSize: 12))).toList()))),
      ]);

  Widget settingsPage() => ListView(padding: const EdgeInsets.all(16), children: [
        const Text('الحفظ بـ GitHub (حتى Claude يوصل الملفات)', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        TextField(controller: ghToken, obscureText: true, decoration: const InputDecoration(labelText: 'GitHub Token')),
        TextField(controller: ghOwner, decoration: const InputDecoration(labelText: 'الحساب')),
        TextField(controller: ghRepo, decoration: const InputDecoration(labelText: 'المستودع')),
        SwitchListTile(
            title: const Text('احفظ نسخة بالموبايل (Download/Mixamo)'),
            value: savePhone,
            onChanged: (v) => setState(() => savePhone = v)),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () async {
            await prefs?.setString('ghToken', ghToken.text.trim());
            await prefs?.setString('ghOwner', ghOwner.text.trim());
            await prefs?.setString('ghRepo', ghRepo.text.trim());
            await prefs?.setBool('savePhone', savePhone);
            try {
              if (gh.ok) await gh.read('manifest.json');
              toast('انحفظ ✅');
            } catch (e) {
              toast('$e');
            }
          },
          child: const Text('حفظ وفحص'),
        ),
        const SizedBox(height: 20),
        const Text('الإعدادات الثابتة: FBX Binary • 30 FPS • بدون Keyframe Reduction • نفس الشخصية لكل الحركات',
            style: TextStyle(fontSize: 12, color: Colors.white70)),
      ]);
}
