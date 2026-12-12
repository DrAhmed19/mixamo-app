import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'browser.dart';
import 'api.dart';
import 'theme.dart';

/// Catalog of asset packs, fully driven by `_catalog/catalog.json` in the library repo.
/// Claude edits that file; the app never needs a rebuild to show new packs.
class CatalogPage extends StatefulWidget {
  final GitHub Function() gh;
  final Future<void> Function() onQueued;
  const CatalogPage({super.key, required this.gh, required this.onQueued});
  @override
  State<CatalogPage> createState() => CatalogPageState();
}

class CatalogPageState extends State<CatalogPage> {
  Map<String, dynamic>? data;
  Map<String, String> queueStatus = {};
  String cat = 'all';
  String q = '';
  bool loading = false;
  String? error;
  final Map<String, double> uploading = {};

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 1500), load);
  }

  void toast(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> load() async {
    final gh = widget.gh();
    if (!gh.ok) {
      setState(() => error = 'حط توكن GitHub بالإعدادات أول');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final c = await gh.read('_catalog/catalog.json');
      final qq = await gh.read('_queue/queue.json');
      final st = <String, String>{};
      if (qq != null) {
        for (final it in (jsonDecode(qq[0])['items'] as List? ?? [])) {
          st['${it['id']}'] = '${it['status']}';
        }
      }
      setState(() {
        data = c == null ? {'categories': [], 'items': []} : jsonDecode(c[0]);
        queueStatus = st;
      });
    } catch (e) {
      setState(() => error = '$e');
    }
    setState(() => loading = false);
  }

  String statusOf(Map it) {
    if (it['status'] == 'in_library') return 'in_library';
    return queueStatus['cat-${it['id']}'] ?? 'available';
  }

  Future<void> addToQueue(Map it, {String status = 'pending', String? file}) async {
    final gh = widget.gh();
    final cur = await gh.read('_queue/queue.json');
    final d = cur == null ? {'items': []} : jsonDecode(cur[0]);
    final items = (d['items'] as List);
    items.removeWhere((x) => x['id'] == 'cat-${it['id']}');
    items.add({
      'id': 'cat-${it['id']}',
      'name': it['title'],
      'url': it['auto_url'] ?? it['url'],
      'dest': it['dest'] ?? it['id'],
      'method': it['method'],
      if (it['match'] != null) 'match': it['match'],
      'status': status,
      if (file != null) 'file': file,
      'requested_at': DateTime.now().toIso8601String(),
    });
    await gh.put('_queue/queue.json', utf8.encode(const JsonEncoder.withIndent('  ').convert(d)), 'request ${it['id']}', sha: cur?[1]);
    setState(() => queueStatus['cat-${it['id']}'] = status);
  }

  Future<void> request(Map it) async {
    try {
      await addToQueue(it);
      toast('انضاف للطلبات ⏳');
      widget.onQueued();
    } catch (e) {
      toast('$e');
    }
  }

  Future<void> uploadManual(Map it) async {
    final files = await openFiles();
    if (files.isEmpty) return;
    var total = 0;
    for (final f in files) {
      total += await f.length();
    }
    setState(() => uploading['${it['id']}'] = 0);
    try {
      var done = 0;
      for (final f in files) {
        final before = done;
        await widget.gh().putStream(it['dest'] ?? it['id'], f.name, f.openRead(), onProgress: (s) {
          setState(() => uploading['${it['id']}'] = total > 0 ? (before + s) / total : 0);
        });
        done += await f.length();
      }
      await addToQueue(it, status: 'uploaded', file: '${it['dest'] ?? it['id']}/ (${files.length} ملف)');
      toast('انرفع ✅ Claude يرتبه بالمكتبة');
    } catch (e) {
      if (mounted) {
        showDialog(context: context, builder: (_) => AlertDialog(title: const Text('فشل الرفع'), content: SelectableText('$e')));
      }
    }
    setState(() => uploading.remove('${it['id']}'));
  }

  void showManual(Map it) {
    final steps = '${it['steps'] ?? data?['manual_steps'] ?? ''}'.split('\n').where((l) => l.trim().isNotEmpty).toList();
    showModalBottomSheet(
      context: context,
      backgroundColor: C.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 44, height: 5, decoration: BoxDecoration(color: C.line, borderRadius: BorderRadius.circular(9)))),
              const SizedBox(height: 16),
              Text('${it['title']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text('تنزيل يدوي', style: TextStyle(color: C.sub)),
              const SizedBox(height: 14),
              ...steps.asMap().entries.map((e) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        width: 24, height: 24, alignment: Alignment.center,
                        decoration: BoxDecoration(gradient: C.grad, borderRadius: BorderRadius.circular(8)),
                        child: Text('${e.key + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(e.value, style: const TextStyle(height: 1.45))),
                    ]),
                  )),
              const SizedBox(height: 8),
              GradButton(
                label: 'افتح الموقع داخل التطبيق',
                icon: Icons.travel_explore_rounded,
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: BrowserPage(item: it, gh: widget.gh, onDone: (n) async {
                    await addToQueue(it, status: 'uploaded', file: '${it['dest'] ?? it['id']}/ ($n ملف)');
                  }))));
                },
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () {
                    Navigator.pop(context);
                    uploadManual(it);
                  },
                  icon: const Icon(Icons.upload_file_rounded),
                  label: const Text('نزّلته ← ارفع الملفات (تكدر تختار أكثر من ملف)'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (data == null) {
      return Center(
        child: loading
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(30),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(error ?? '', textAlign: TextAlign.center, style: const TextStyle(color: C.sub)),
                  const SizedBox(height: 12),
                  FilledButton.tonal(onPressed: load, child: const Text('حمّل الكتالوج')),
                ]),
              ),
      );
    }
    final cats = (data!['categories'] as List? ?? []);
    var items = (data!['items'] as List? ?? []).cast<Map>();
    if (cat == 'rec') {
      items = items.where((i) => i['recommended'] == true).toList();
    } else if (cat != 'all') {
      items = items.where((i) => i['category'] == cat).toList();
    }
    if (q.isNotEmpty) items = items.where((i) => '${i['title']} ${i['desc']} ${i['tags'] ?? ''}'.toLowerCase().contains(q.toLowerCase())).toList();
    final inLib = (data!['items'] as List).where((i) => i['status'] == 'in_library').length;

    return RefreshIndicator(
      onRefresh: load,
      child: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: SectionTitle('المكتبات', sub: '${(data!['items'] as List).length} حزمة • $inLib موجودة بالمكتبة • يتحدث وحده من GitHub'),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              onChanged: (v) => setState(() => q = v),
              decoration: const InputDecoration(hintText: 'ابحث بالحزم…', prefixIcon: Icon(Icons.search_rounded)),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              chip('all', 'الكل'),
              chip('rec', '⭐ مقترحة'),
              ...cats.map((c) => chip('${c['id']}', '${c['title']}')),
            ]),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        SliverList.builder(itemCount: items.length, itemBuilder: (c, i) => card(items[i])),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ]),
    );
  }

  Widget chip(String id, String label) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ChoiceChip(
          label: Text(label),
          selected: cat == id,
          onSelected: (_) => setState(() => cat = id),
          selectedColor: C.violet.withValues(alpha: 0.3),
          showCheckmark: false,
        ),
      );

  Widget card(Map it) {
    final st = statusOf(it);
    final up = uploading['${it['id']}'];
    final stLabel = {
      'in_library': 'بالمكتبة',
      'moved': 'بالمكتبة',
      'pending': 'بالانتظار',
      'working': 'يتنزل',
      'done': 'نزل • ينتظر الترتيب',
      'uploaded': 'انرفع • ينتظر الترتيب',
      'failed': 'فشل',
      'available': '',
    }[st];
    final stColor = st == 'in_library' || st == 'moved' ? C.green : st == 'failed' ? C.red : C.amber;
    final manual = it['method'] == 'manual' || st == 'failed';
    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(color: C.violet.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
            child: Center(child: Text('${it['emoji'] ?? '📦'}', style: const TextStyle(fontSize: 22))),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${it['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
              if ('${it['desc'] ?? ''}'.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 4), child: Text('${it['desc']}', style: const TextStyle(color: C.sub, fontSize: 13, height: 1.4))),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          Pill('${it['source']}', color: C.cyan),
          Pill('${it['license']}', color: '${it['license']}' == 'CC0' ? C.green : C.amber),
          if (it['models'] != null) Pill('${it['models']} قطعة', color: C.sub),
          if (stLabel != null && stLabel.isNotEmpty) Pill(stLabel, color: stColor),
        ]),
        if (up != null) ...[
          const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: up, minHeight: 6, backgroundColor: C.line, color: C.cyan)),
        ],
        if (st != 'in_library' && st != 'moved' && up == null) ...[
          const SizedBox(height: 12),
          Row(children: [
            if (it['method'] != 'manual' && (st == 'available'))
              Expanded(child: GradButton(label: 'نزّل', icon: Icons.download_rounded, onTap: () => request(it))),
            if (manual) ...[
              if (it['method'] != 'manual' && st == 'available') const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () => showManual(it),
                  icon: const Icon(Icons.pan_tool_alt_rounded),
                  label: const Text('تنزيل يدوي'),
                ),
              ),
            ],
          ]),
        ],
      ]),
    );
  }
}
