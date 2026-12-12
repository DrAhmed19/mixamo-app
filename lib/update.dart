import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'theme.dart';

const _repo = 'DrAhmed19/mixamo-app';

class Release {
  final int build;
  final String name, notes, url;
  final int size;
  Release(this.build, this.name, this.notes, this.url, this.size);
}

class Updater {
  static Future<int> currentBuild() async => int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
  static Future<String> currentVersion() async {
    final p = await PackageInfo.fromPlatform();
    return '${p.version} (${p.buildNumber})';
  }

  static Future<Release?> latest() async {
    final r = await http.get(Uri.parse('https://api.github.com/repos/$_repo/releases/latest'), headers: {'Accept': 'application/vnd.github+json'});
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body);
    final tag = '${j['tag_name']}';
    final build = int.tryParse(tag.split('.').last) ?? 0;
    final assets = (j['assets'] as List? ?? []);
    Map? a;
    for (final x in assets) {
      if ('${x['name']}'.contains('arm64')) a = x;
    }
    a ??= assets.isNotEmpty ? assets.first : null;
    if (a == null) return null;
    return Release(build, '${j['name'] ?? tag}', '${j['body'] ?? ''}', '${a['browser_download_url']}', (a['size'] as num?)?.toInt() ?? 0);
  }

  /// Shows the update sheet if a newer build exists. Returns true if one was found.
  static Future<bool> check(BuildContext context, {bool silent = true}) async {
    try {
      final rel = await latest();
      final cur = await currentBuild();
      if (rel == null || rel.build <= cur) {
        if (!silent && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('عندك آخر إصدار ✅')));
        }
        return false;
      }
      if (context.mounted) {
        await showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          backgroundColor: C.surface,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
          builder: (_) => Directionality(textDirection: TextDirection.rtl, child: _UpdateSheet(rel: rel, cur: cur)),
        );
      }
      return true;
    } catch (_) {
      if (!silent && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ما گدرت أتحقق من التحديثات')));
      }
      return false;
    }
  }
}

class _UpdateSheet extends StatefulWidget {
  final Release rel;
  final int cur;
  const _UpdateSheet({required this.rel, required this.cur});
  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> {
  double? progress;
  String status = '';
  bool busy = false;

  void start() {
    setState(() {
      busy = true;
      status = 'جاري التنزيل…';
      progress = 0;
    });
    try {
      OtaUpdate().execute(widget.rel.url, destinationFilename: 'mixamo_update.apk').listen((e) {
        setState(() {
          switch (e.status) {
            case OtaStatus.DOWNLOADING:
              progress = (double.tryParse(e.value ?? '0') ?? 0) / 100;
              status = 'جاري التنزيل… ${e.value}%';
              break;
            case OtaStatus.INSTALLING:
              progress = 1;
              status = 'جاري فتح التثبيت…';
              break;
            default:
              if (e.status.toString().contains('ERROR') || e.status.toString().contains('CANCELED')) {
                busy = false;
                status = 'صار خطأ: ${e.value ?? e.status}';
              }
          }
        });
      }, onError: (e) => setState(() {
            busy = false;
            status = 'صار خطأ: $e';
          }));
    } catch (e) {
      setState(() {
        busy = false;
        status = 'صار خطأ: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rel;
    final mb = (r.size / 1024 / 1024).toStringAsFixed(1);
    final notes = r.notes.split('\n').where((l) => l.trim().isNotEmpty && !l.contains('Co-Authored') && !l.contains('Claude-Session')).toList();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 44, height: 5, decoration: BoxDecoration(color: C.line, borderRadius: BorderRadius.circular(9)))),
          const SizedBox(height: 18),
          Row(children: [
            Container(
              width: 52, height: 52,
              decoration: BoxDecoration(gradient: C.grad, borderRadius: BorderRadius.circular(16)),
              child: const Icon(Icons.system_update_rounded, color: Colors.white, size: 28),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('تحديث جديد متوفر', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('الإصدار ${r.build} • $mb MB • عندك ${widget.cur}', style: const TextStyle(color: C.sub, fontSize: 13)),
              ]),
            ),
          ]),
          const SizedBox(height: 18),
          const Text('شنو الجديد', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(maxHeight: 180),
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.line)),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: (notes.isEmpty ? ['تحسينات عامة'] : notes)
                    .map((l) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Padding(padding: EdgeInsets.only(top: 6), child: Icon(Icons.circle, size: 6, color: C.cyan)),
                            const SizedBox(width: 8),
                            Expanded(child: Text(l.replaceFirst(RegExp(r'^[-*•]\s*'), ''), textDirection: TextDirection.ltr, textAlign: TextAlign.right, style: const TextStyle(fontSize: 13.5, height: 1.4))),
                          ]),
                        ))
                    .toList(),
              ),
            ),
          ),
          const SizedBox(height: 18),
          if (progress != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(value: progress, minHeight: 8, backgroundColor: C.line, color: C.cyan),
            ),
            const SizedBox(height: 8),
            Text(status, style: const TextStyle(color: C.sub, fontSize: 13)),
            const SizedBox(height: 14),
          ],
          GradButton(label: busy ? 'جاري التحديث' : 'حدّث الآن', icon: Icons.download_rounded, busy: busy, onTap: start),
          const SizedBox(height: 8),
          Center(child: TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('بعدين', style: TextStyle(color: C.sub)))),
        ]),
      ),
    );
  }
}
