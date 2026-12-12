import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

const _base = 'https://www.mixamo.com/api/v1';

class Anim {
  final String id;
  final String name;
  final String desc;
  Anim(this.id, this.name, this.desc);
}

class Mixamo {
  String token;
  Mixamo(this.token);

  Map<String, String> get _h => {
        'Authorization': 'Bearer $token',
        'X-Api-Key': 'mixamo2',
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  Future<dynamic> _get(String url) async {
    final r = await http.get(Uri.parse(url), headers: _h);
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw 'انتهى تسجيل الدخول — سجّل دخول مرة ثانية';
    }
    if (r.statusCode >= 400) throw 'خطأ ${r.statusCode}';
    return jsonDecode(r.body);
  }

  /// returns [id, name]
  Future<List<String>> primaryCharacter() async {
    final j = await _get('$_base/characters/primary');
    return [
      '${j['primary_character_id']}',
      '${j['primary_character_name'] ?? 'character'}'
    ];
  }

  Future<List<Anim>> search(String q, {int maxPages = 5}) async {
    final out = <Anim>[];
    for (var page = 1; page <= maxPages; page++) {
      final j = await _get(
          '$_base/products?page=$page&limit=96&order=&type=Motion&query=${Uri.encodeQueryComponent(q)}');
      final res = (j['results'] as List?) ?? [];
      for (final p in res) {
        out.add(Anim('${p['id']}', '${p['name']}', '${p['description'] ?? ''}'));
      }
      final pages = (j['pagination']?['num_pages'] as num?)?.toInt() ?? 1;
      if (page >= pages) break;
    }
    return out;
  }

  /// Exports one animation and returns the FBX bytes.
  /// Returns map: bytes, inPlace (bool actually applied)
  Future<Map<String, dynamic>> export({
    required String animId,
    required String name,
    required String characterId,
    required bool skin,
    required bool wantInPlace,
    String fps = '30',
  }) async {
    final p = await _get('$_base/products/$animId?similar=0&character_id=$characterId');
    final details = p['details'] ?? {};
    final gms = Map<String, dynamic>.from(details['gms_hash'] ?? {});
    final supportsInPlace = details['supports_inplace'] == true;
    final params = (gms['params'] as List?) ?? [];
    gms['params'] = params.map((e) => (e is List && e.length > 1) ? e[1] : e).join(',');
    final inPlace = supportsInPlace && wantInPlace;
    if (supportsInPlace) gms['inplace'] = inPlace;

    final body = {
      'character_id': characterId,
      'gms_hash': [gms],
      'preferences': {
        'format': 'fbx7',
        'skin': skin ? 'true' : 'false',
        'fps': fps,
        'reducekf': '0',
      },
      'product_name': name,
      'type': 'Motion',
    };
    final r = await http.post(Uri.parse('$_base/animations/export'),
        headers: _h, body: jsonEncode(body));
    if (r.statusCode >= 400) throw 'فشل التصدير (${r.statusCode})';

    // poll
    final start = DateTime.now();
    while (true) {
      await Future.delayed(const Duration(milliseconds: 1500));
      final m = await http.get(Uri.parse('$_base/characters/$characterId/monitor'), headers: _h);
      if (m.statusCode >= 400 && m.statusCode != 404) throw 'فشل المتابعة (${m.statusCode})';
      if (m.statusCode == 200 || m.statusCode == 202) {
        final j = jsonDecode(m.body);
        final st = j['status'];
        if (st == 'completed') {
          final f = await http.get(Uri.parse('${j['job_result']}'));
          if (f.statusCode >= 400) throw 'فشل تحميل الملف';
          return {'bytes': f.bodyBytes, 'inPlace': inPlace};
        }
        if (st == 'failed') throw 'ميكسامو رفض الحركة';
      }
      if (DateTime.now().difference(start).inSeconds > 120) throw 'تأخر كثير';
    }
  }
}

class GitHub {
  final String token, owner, repo;
  GitHub(this.token, this.owner, this.repo);
  bool get ok => token.isNotEmpty && owner.isNotEmpty && repo.isNotEmpty;

  Map<String, String> get _h => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      };

  String _url(String path) =>
      'https://api.github.com/repos/$owner/$repo/contents/${path.split('/').map(Uri.encodeComponent).join('/')}';

  /// returns [contentString, sha] or null
  Future<List<String>?> read(String path) async {
    final r = await http.get(Uri.parse(_url(path)), headers: _h);
    if (r.statusCode == 404) return null;
    if (r.statusCode >= 400) throw 'GitHub ${r.statusCode}: تأكد من التوكن والمستودع';
    final j = jsonDecode(r.body);
    final c = utf8.decode(base64.decode((j['content'] as String).replaceAll('\n', '')));
    return [c, '${j['sha']}'];
  }

  Future<String?> put(String path, Uint8List bytes, String msg, {String? sha, String? branch}) async {
    final body = {'message': msg, 'content': base64.encode(bytes), if (sha != null) 'sha': sha, if (branch != null) 'branch': branch};
    final r = await http.put(Uri.parse(_url(path)), headers: _h, body: jsonEncode(body));
    if (r.statusCode >= 400) {
      var msg = '';
      try {
        msg = '${jsonDecode(r.body)['message']}';
      } catch (_) {}
      throw 'GitHub رفع ${r.statusCode}: $msg';
    }
    return '${jsonDecode(r.body)['content']?['sha']}';
  }

  /// Creates [branch] from main if it doesn't exist.
  Future<void> ensureBranch(String branch) async {
    final base = 'https://api.github.com/repos/$owner/$repo/git';
    final r = await http.get(Uri.parse('$base/ref/heads/$branch'), headers: _h);
    if (r.statusCode == 200) return;
    final m = await http.get(Uri.parse('$base/ref/heads/main'), headers: _h);
    if (m.statusCode >= 400) throw 'GitHub ${m.statusCode}';
    final sha = jsonDecode(m.body)['object']['sha'];
    final c = await http.post(Uri.parse('$base/refs'), headers: _h, body: jsonEncode({'ref': 'refs/heads/$branch', 'sha': sha}));
    if (c.statusCode >= 400 && c.statusCode != 422) throw 'GitHub فرع ${c.statusCode}: ${c.body.length > 200 ? c.body.substring(0, 200) : c.body}';
  }

  /// Uploads a (possibly huge) stream to the `inbox` branch as parts of ~24MB:
  /// `<dir>/<name>.part001`, `.part002`, … Returns number of parts.
  Future<int> putStream(String dir, String name, Stream<List<int>> data, {void Function(int sentBytes)? onProgress}) async {
    await ensureBranch('inbox');
    const size = 8 * 1024 * 1024;
    var buf = BytesBuilder(copy: false);
    var part = 0, sent = 0;
    Future<void> flush() async {
      if (buf.length == 0) return;
      part++;
      final bytes = buf.takeBytes();
      final p = '$dir/$name.part${part.toString().padLeft(3, '0')}';
      String? old;
      final e = await http.get(Uri.parse('${_url(p)}?ref=inbox'), headers: _h);
      if (e.statusCode == 200) old = '${jsonDecode(e.body)['sha']}';
      await put(p, bytes, 'inbox upload $name part $part', sha: old, branch: 'inbox');
      sent += bytes.length;
      onProgress?.call(sent);
    }

    await for (final chunk in data) {
      buf.add(chunk);
      if (buf.length >= size) await flush();
    }
    await flush();
    return part;
  }
}
