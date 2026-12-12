import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'api.dart';
import 'theme.dart';

/// In-app browser: the user taps the site's own download buttons; any file download is
/// intercepted and streamed straight to GitHub (inbox branch) — no file picking needed.
class BrowserPage extends StatefulWidget {
  final Map item;
  final GitHub Function() gh;
  final Future<void> Function(int files) onDone;
  const BrowserPage({super.key, required this.item, required this.gh, required this.onDone});
  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  late final WebViewController web;
  final List<String> log = [];
  double? progress;
  int uploaded = 0;
  bool busy = false;

  static final _fileRe = RegExp(r'\.(zip|rar|7z|glb|gltf|fbx|bin|png|jpg|ogg|wav|mp3|ttf|otf)$', caseSensitive: false);

  bool isFile(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return false;
    return _fileRe.hasMatch(u.path) ||
        url.contains('drive.usercontent.google.com/download') ||
        url.contains('itchio-mirror') ||
        (url.contains('googleusercontent.com') && url.contains('download'));
  }

  @override
  void initState() {
    super.initState();
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) {
          if (isFile(r.url)) {
            grab(r.url);
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
        onProgress: (p) => setState(() => progress = p < 100 ? p / 100 : null),
      ))
      ..loadRequest(Uri.parse('${widget.item['url']}'));
  }

  Future<void> grab(String url) async {
    if (busy) return;
    setState(() {
      busy = true;
      log.insert(0, '⬇️ جاري التنزيل والرفع…');
    });
    try {
      final req = http.Request('GET', Uri.parse(url))..headers['User-Agent'] = 'Mozilla/5.0 (Linux; Android 14) Chrome/131 Mobile';
      final res = await http.Client().send(req);
      if (res.statusCode >= 400) throw 'HTTP ${res.statusCode}';
      final segs = Uri.parse(url).pathSegments;
      var name = Uri.decodeComponent(segs.isNotEmpty ? segs.last : 'file.zip');
      final cd = res.headers['content-disposition'] ?? '';
      final m = RegExp(r'filename\*?=(?:UTF-8..)?"?([^";]+)').firstMatch(cd);
      if (m != null) name = Uri.decodeComponent(m.group(1)!);
      if (!name.contains('.')) name = '$name.zip';
      if ((res.headers['content-type'] ?? '').contains('text/html')) throw 'الموقع رجّع صفحة بدل ملف، جرّب مرة ثانية';
      final total = res.contentLength ?? 0;
      // 1) download fully to a temp file first (the link expires fast and the server closes idle connections)
      final tmp = File('${(await getTemporaryDirectory()).path}/dl_${DateTime.now().millisecondsSinceEpoch}');
      final sink = tmp.openWrite();
      var got = 0;
      await for (final c in res.stream) {
        sink.add(c);
        got += c.length;
        setState(() => log[0] = '⬇️ $name  ${(got / 1048576).toStringAsFixed(1)}${total > 0 ? ' / ${(total / 1048576).toStringAsFixed(1)}' : ''} MB');
      }
      await sink.close();
      // 2) upload from the file
      final size = await tmp.length();
      await widget.gh().putStream('${widget.item['dest'] ?? widget.item['id']}', name, tmp.openRead(), onProgress: (s) {
        setState(() => log[0] = '⬆️ $name  ${(s / 1048576).toStringAsFixed(1)} / ${(size / 1048576).toStringAsFixed(1)} MB');
      });
      try {
        await tmp.delete();
      } catch (_) {}
      uploaded++;
      setState(() => log.insert(0, '✅ $name انرفع لـ GitHub'));
      await widget.onDone(uploaded);
    } catch (e) {
      setState(() => log.insert(0, '❌ $e'));
    }
    setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          backgroundColor: C.surface,
          title: Text('${widget.item['title']}', style: const TextStyle(fontSize: 16)),
          actions: [IconButton(onPressed: () => web.reload(), icon: const Icon(Icons.refresh_rounded))],
        ),
        body: Column(children: [
          if (progress != null) LinearProgressIndicator(value: progress, minHeight: 3, color: C.cyan),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: C.card,
            child: Row(children: [
              if (busy) const Padding(padding: EdgeInsetsDirectional.only(end: 10), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
              Expanded(
                child: Text(
                  log.isEmpty ? 'اضغط زر التنزيل بالموقع (Download / No thanks…)، والتطبيق يرفع الملف لـ GitHub وحده.' : log.take(3).join('\n'),
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
              ),
            ]),
          ),
          Expanded(child: WebViewWidget(controller: web)),
        ]),
      );
}
