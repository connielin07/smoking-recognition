import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'research_screens.dart';
import 'activity_training.dart';
import 'user_account.dart';
import 'watch_motion.dart';

class UserShell extends StatefulWidget {
  const UserShell({super.key, this.gateway, this.api});
  final WatchSensorGateway? gateway;
  final UserAccountApi? api;
  @override
  State<UserShell> createState() => _UserShellState();
}

class _UserShellState extends State<UserShell> {
  late final api = widget.api ?? UserAccountApi();
  Map<String, dynamic>? user;
  List<Map<String, dynamic>> records = [];
  Map<String, dynamic> watch = {};
  String dominant = '', wrist = '';
  String? handsOwner;
  String? error;
  int tab = 0;
  bool cellular = false, busy = false, refreshAgain = false, needsLogin = false;
  bool serverRefreshing = false, watchRefreshing = false;
  StreamSubscription<Map<String, dynamic>>? subscription;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_load());
      unawaited(_loadWatch());
    });
    subscription = widget.gateway?.events.listen(
      (e) {
        final type = e['type'];
        if (type == 'status' || type == 'watchState') {
          unawaited(_loadWatch());
        } else if (type == 'file' || type == 'upload' || type == 'account') {
          unawaited(_load(refreshServer: type == 'account'));
        }
      },
      onError: (Object e) {
        if (mounted) setState(() => error = userError(e));
      },
    );
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  Future<void> _load({bool refreshServer = true}) async {
    if (busy) {
      refreshAgain = true;
      return;
    }
    busy = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      var state = <String, dynamic>{};
      var items = <Map<String, dynamic>>[];
      if (widget.gateway != null) {
        state = await api.state();
        if (mounted) {
          setState(() {
            user = state['user'] == null
                ? null
                : Map<String, dynamic>.from(state['user'] as Map);
            cellular = state['cellular'] == true;
            needsLogin = state['needs_login'] == true;
            final owner = user?['id']?.toString() ?? 'guest';
            if (handsOwner != owner) {
              records = [];
              handsOwner = owner;
              dominant = prefs.getString('dominant_$owner') ?? '';
              wrist = prefs.getString('wrist_$owner') ?? '';
            }
          });
        }
        items = await api.records();
      }
      final owner = (state['user'] as Map?)?['id']?.toString() ?? 'guest';
      if (mounted) {
        setState(() {
          user = state['user'] == null
              ? null
              : Map<String, dynamic>.from(state['user'] as Map);
          records = items;
          cellular = state['cellular'] == true;
          needsLogin = state['needs_login'] == true;
          if (handsOwner != owner) {
            handsOwner = owner;
            dominant = prefs.getString('dominant_$owner') ?? '';
            wrist = prefs.getString('wrist_$owner') ?? '';
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = userError(e));
    } finally {
      if (refreshServer && user != null) unawaited(_refreshServer());
      busy = false;
      if (refreshAgain && mounted) {
        refreshAgain = false;
        await _load(refreshServer: false);
      }
    }
  }

  Future<void> _loadWatch() async {
    if (watchRefreshing || widget.gateway == null) return;
    watchRefreshing = true;
    try {
      final status = await widget.gateway!.status();
      if (mounted) setState(() => watch = status);
    } catch (e) {
      if (mounted) setState(() => error = userError(e));
    } finally {
      watchRefreshing = false;
    }
  }

  Future<void> _refreshServer() async {
    if (serverRefreshing || !mounted) return;
    serverRefreshing = true;
    try {
      await api.request('list');
    } catch (_) {
      // Cached local data remains available offline.
    } finally {
      serverRefreshing = false;
      if (mounted) await _load(refreshServer: false);
    }
  }

  Future<void> _saveHands() async {
    final owner = user?['id']?.toString() ?? 'guest';
    final p = await SharedPreferences.getInstance();
    if (!await p.setString('dominant_$owner', dominant) ||
        !await p.setString('wrist_$owner', wrist)) {
      throw StateError('設定儲存失敗');
    }
  }

  Future<void> _account() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AccountScreen(api: api)),
    );
    await _load();
  }

  Future<void> _start() async {
    if (widget.gateway == null) {
      setState(() => error = '真實收集需要 iPhone 與 Apple Watch；此裝置不產生示範研究紀錄。');
      return;
    }
    if (dominant.isEmpty || wrist.isEmpty) {
      setState(() => tab = 2);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('請先設定慣用手與配戴手，之後不用重填。')));
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserRecordingScreen(
          gateway: widget.gateway!,
          api: api,
          contextData: {
            'account_id': user?['id']?.toString(),
            'participant_id': user?['participant_id'] ?? '',
            'dominant_hand': dominant,
            'wearing_wrist': wrist,
            'collection_mode': 'manual',
            'record_source': 'user_report',
            'start_reason': 'user_start',
          },
        ),
      ),
    );
    await _load();
  }

  Future<void> _claim(Map<String, dynamic> r) async {
    if (dominant.isEmpty || wrist.isEmpty) {
      setState(() => tab = 2);
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('這筆錄製屬於你嗎？'),
        content: Text('${r['session_id']}\n確認後會綁定目前帳號並自動上傳；不會自行改成真實抽菸。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('確認歸屬'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await api.saveRecord({
        ...r,
        'dominant_hand': const {'left', 'right'}.contains(r['dominant_hand'])
            ? r['dominant_hand']
            : dominant,
        'wearing_wrist': const {'left', 'right'}.contains(r['wearing_wrist'])
            ? r['wearing_wrist']
            : wrist,
      }, claim: true);
      await _load();
    } catch (e) {
      if (mounted) setState(() => error = userError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final own = records
        .where(
          (r) => user == null
              ? r['account_id'] == null
              : r['account_id']?.toString() == user!['id'].toString(),
        )
        .toList();
    final name = user?['name']?.toString().trim() ?? '';
    final email = user?['email']?.toString().trim() ?? '';
    final greeting = user == null
        ? '訪客'
        : name.isNotEmpty
        ? name
        : email.isNotEmpty
        ? email
        : '使用者';
    final today = DateTime.now();
    final daily = recordingCollections(own).where((r) {
      final t = (r['start_unix_s'] as num?)?.toDouble();
      if (t == null || r['record_source'] != 'user_report') return false;
      final d = DateTime.fromMillisecondsSinceEpoch((t * 1000).round())
          .toLocal();
      return d.year == today.year &&
          d.month == today.month &&
          d.day == today.day;
    }).toList();
    final seconds = daily.fold<double>(
      0,
      (sum, r) =>
          sum +
          ((r['end_unix_s'] as num?)?.toDouble() ?? 0) -
          ((r['start_unix_s'] as num?)?.toDouble() ?? 0),
    );
    Widget tile(Map<String, dynamic> r) => Card(
      child: ListTile(
        title: Text(
          r['record_source'] == 'user_report'
              ? '抽菸 · 自行記錄'
              : r['record_source'] == 'simulation'
              ? '模擬資料'
              : '感測錄製 · 待確認',
        ),
        subtitle: Text('${_time(r['start_unix_s'])}\n${_upload(r)}'),
        isThreeLine: true,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                UserRecordDetail(record: r, gateway: widget.gateway),
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(['今日概況', '歷史紀錄', '設定'][tab]),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: '首頁'),
          NavigationDestination(icon: Icon(Icons.history), label: '歷史'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: '設定'),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (error != null) ErrorCard(message: error!),
          if (tab == 0) ...[
            Text(
              '你好，$greeting',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ResearchCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '回顧你的抽菸紀錄',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  const Text('手動六軸記錄 · 模型尚未啟用'),
                  Text(
                    widget.gateway == null
                        ? 'iPhone／Apple Watch 收集功能未在此裝置提供'
                        : watch['reachable'] == true
                        ? 'Apple Watch 已連線'
                        : '請在 Apple Watch 開啟 App',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _start,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('開始記錄抽菸'),
                  ),
                  if (user == null)
                    TextButton(
                      onPressed: _account,
                      child: const Text('登入／註冊，自動保存到帳號'),
                    ),
                ],
              ),
            ),
            ResearchCard(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '今日自行記錄\n${daily.length} 次',
                      style: const TextStyle(fontSize: 20),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '記錄時間\n${(seconds / 60).toStringAsFixed(1)} 分',
                      style: const TextStyle(fontSize: 20),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '待上傳 ${own.where((r) => r['upload_state'] != 'uploaded' && r['account_id'] != null).length} 筆 · 不是抽菸口數',
            ),
            const SizedBox(height: 20),
            const Text(
              '近期紀錄',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            if (own.isEmpty)
              const ResearchCard(child: Text('尚無紀錄。完成錄製後會出現在這裡。')),
            ...own.take(3).map(tile),
          ],
          if (tab == 1) ...[
            const Text(
              '自行記錄與感測錄製',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const Text('模型尚未啟用；未標注的錄製不算抽菸事件。'),
            _HistoryChart(records: own),
            if (own.isEmpty) const ResearchCard(child: Text('尚無歷史紀錄')),
            ...own.map(tile),
          ],
          if (tab == 2) ...[
            ResearchCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    user == null
                        ? '訪客本機模式'
                        : '${user!['email']}\n研究編號 ${user!['participant_id']}',
                  ),
                  if (user == null)
                    FilledButton(
                      onPressed: _account,
                      child: const Text('登入／註冊'),
                    )
                  else
                    TextButton(
                      onPressed: () async {
                        try {
                          await api.request('logout', {});
                          await _load();
                        } catch (e) {
                          if (mounted) setState(() => error = userError(e));
                        }
                      },
                      child: const Text('登出'),
                    ),
                ],
              ),
            ),
            researchDropdown('慣用手', dominant, const {
              'left': '左手',
              'right': '右手',
            }, (v) => setState(() => dominant = v)),
            const SizedBox(height: 12),
            researchDropdown('配戴手', wrist, const {
              'left': '左手',
              'right': '右手',
            }, (v) => setState(() => wrist = v)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () async {
                try {
                  await _saveHands();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('設定已儲存')));
                  }
                } catch (e) {
                  if (mounted) setState(() => error = userError(e));
                }
              },
              child: const Text('儲存配戴設定'),
            ),
            SwitchListTile(
              title: const Text('允許行動網路自動上傳'),
              subtitle: const Text('預設只使用 Wi-Fi；原始資料保留本機'),
              value: cellular,
              onChanged: widget.gateway == null
                  ? null
                  : (v) async {
                      await api.settings(cellular: v);
                      await _load();
                    },
            ),
            TextButton(
              onPressed: widget.gateway == null
                  ? null
                  : () async {
                      await api.retry();
                      await _load();
                    },
              child: const Text('重試待上傳資料'),
            ),
            if (const bool.fromEnvironment('RESEARCH_DIAGNOSTICS'))
              ListTile(
                leading: const Icon(Icons.model_training),
                title: const Text('Research 模型訓練'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ActivityTrainingPage(),
                  ),
                ),
              ),
            if (user?['role'] == 'admin')
              ResearchCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('管理員設定', style: TextStyle(fontSize: 20)),
                    const Text('目前：手動模式\n背景模式不可用：尚無符合用途的全天六軸執行機制與實機驗證。'),
                    if (const bool.fromEnvironment('RESEARCH_DIAGNOSTICS'))
                      const Text('研究驗證版：已啟用生命週期、缺口及電量診斷。'),
                  ],
                ),
              ),
            if (user != null) ...[
              const SizedBox(height: 20),
              const Text('尚未歸屬的本機錄製'),
              ...records
                  .where((r) => r['account_id'] == null)
                  .map(
                    (r) => Card(
                      child: ListTile(
                        title: Text(_time(r['start_unix_s'])),
                        subtitle: Text(r['session_id'] as String),
                        trailing: TextButton(
                          onPressed: () => _claim(r),
                          child: const Text('確認歸屬'),
                        ),
                      ),
                    ),
                  ),
            ],
          ],
        ],
      ),
    );
  }
}

String _stopReason(String reason) => switch (reason) {
  'scene_background' => '手錶離開 App 或返回錶面',
  'scene_inactive' => '手錶畫面轉為不活躍',
  'sensor_error' => '感測器錯誤',
  'storage_error' => '手錶儲存失敗',
  'process_restart' => '手錶程序中斷後重啟',
  'watch_stopped' => '手錶已停止，原因未提供',
  _ => reason,
};

String _time(dynamic t) => t is num
    ? DateTime.fromMillisecondsSinceEpoch((t * 1000).round())
          .toLocal()
          .toString()
          .split('.')
          .first
    : '等待完整檔案';
String _upload(Map<String, dynamic> r) {
  if (r['upload_state'] == 'uploaded') return '已上傳';
  if (r['file_error'] != null) return '檔案需檢查';
  if (r['file_name'] == null) return '等待 Watch 檔案';
  if (r['upload_state'] == 'uploading') return '上傳中';
  if (r['upload_state'] == 'needs_login') return '請重新登入';
  if (r['upload_state'] == 'error') return '上傳需處理：${r['upload_error'] ?? ''}';
  return r['account_id'] == null ? '本機保存' : '等待網路／重試';
}

class _HistoryChart extends StatelessWidget {
  const _HistoryChart({required this.records});
  final List<Map<String, dynamic>> records;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = List.generate(
      7,
      (i) => DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(Duration(days: 6 - i)),
    );
    final counts = days
        .map(
          (day) => recordingCollections(records).where((r) {
            if (r['record_source'] != 'user_report' ||
                r['start_unix_s'] is! num) {
              return false;
            }
            final d = DateTime.fromMillisecondsSinceEpoch(
              ((r['start_unix_s'] as num) * 1000).round(),
            ).toLocal();
            return d.year == day.year &&
                d.month == day.month &&
                d.day == day.day;
          }).length,
        )
        .toList();
    final max = counts.fold<int>(1, (a, b) => a > b ? a : b);
    return ResearchCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('近 7 日自行記錄次数'),
          const SizedBox(height: 12),
          SizedBox(
            height: 140,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(
                7,
                (i) => Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text('${counts[i]}'),
                      const SizedBox(height: 4),
                      Container(
                        height: 4 + 80 * counts[i] / max,
                        width: 22,
                        decoration: BoxDecoration(
                          color: researchOrange,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      Text(
                        '${days[i].month}/${days[i].day}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, required this.api});
  final UserAccountApi api;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final email = TextEditingController(),
      password = TextEditingController(),
      confirm = TextEditingController(),
      name = TextEditingController(),
      code = TextEditingController();
  final form = GlobalKey<FormState>();
  String mode = 'login';
  String? message;
  bool busy = false;
  @override
  void dispose() {
    for (final c in [email, password, confirm, name, code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await widget.api.request(mode, {
        'email': email.text.trim(),
        'password': password.text,
        'name': name.text.trim(),
        'code': code.text.trim(),
      });
      if (!mounted) return;
      if (mode == 'login') {
        Navigator.pop(context);
        return;
      }
      setState(() {
        message = mode == 'forgot'
            ? '若此 email 有帳號，將收到重設碼'
            : mode == 'verify' || mode == 'reset'
            ? '已完成，請登入'
            : '請查看 email，輸入六位驗證碼';
        mode = mode == 'register' || mode == 'resend'
            ? 'verify'
            : mode == 'forgot'
            ? 'reset'
            : 'login';
        password.clear();
        confirm.clear();
      });
    } catch (e) {
      if (mounted) setState(() => message = userError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final needsPassword = ['login', 'register', 'reset'].contains(mode);
    return Scaffold(
      appBar: AppBar(title: const Text('你的抽菸紀錄')),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(28),
          children: [
            const Icon(Icons.lock_outline, size: 54, color: researchOrange),
            const SizedBox(height: 20),
            Text(
              {
                'login': '歡迎回來',
                'register': '建立帳號',
                'verify': '驗證 email',
                'forgot': '忘記密碼',
                'reset': '重設密碼',
                'resend': '重寄驗證碼',
              }[mode]!,
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
            ),
            const Text('email 驗證後自動建立研究編號，不需配對碼。'),
            const SizedBox(height: 20),
            TextFormField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'email'),
              validator: (v) =>
                  v != null &&
                      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v.trim())
                  ? null
                  : '請輸入有效 email',
            ),
            if (mode == 'register')
              TextFormField(
                controller: name,
                decoration: const InputDecoration(labelText: '顯示名稱（選填）'),
              ),
            if (needsPassword) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(labelText: '密碼'),
                validator: (v) => v == null || v.isEmpty
                    ? '請輸入密碼'
                    : mode != 'login' && v.length < 12
                    ? '至少 12 個字元'
                    : null,
              ),
            ],
            if (['register', 'reset'].contains(mode)) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: confirm,
                obscureText: true,
                decoration: const InputDecoration(labelText: '確認密碼'),
                validator: (v) => v == password.text ? null : '密碼不一致',
              ),
            ],
            if (['verify', 'reset'].contains(mode)) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: code,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '六位驗證碼'),
                validator: (v) =>
                    RegExp(r'^\d{6}$').hasMatch(v ?? '') ? null : '請填六位數字',
              ),
            ],
            if (message != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(message!),
              ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: busy ? null : submit,
              child: Text(busy ? '處理中…' : '繼續'),
            ),
            Wrap(
              children: [
                TextButton(
                  onPressed: busy ? null : () => setState(() => mode = 'login'),
                  child: const Text('登入'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() => mode = 'register'),
                  child: const Text('註冊'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() => mode = 'forgot'),
                  child: const Text('忘記密碼'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() => mode = 'resend'),
                  child: const Text('重寄驗證碼'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class UserRecordDetail extends StatelessWidget {
  const UserRecordDetail({super.key, required this.record, this.gateway});
  final Map<String, dynamic> record;
  final WatchSensorGateway? gateway;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('紀錄詳情')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        ResearchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_time(record['start_unix_s'])),
              Text(
                '樣本 ${record['sample_count'] ?? 0} · ${record['sampling_hz'] ?? '—'} Hz',
              ),
              Text(_upload(record)),
              Text(
                record['record_source'] == 'user_report'
                    ? '來源：使用者自行記錄抽菸'
                    : '來源：未確認或模擬資料',
              ),
              const Text('模型尚未啟用；未知口數不記為零。'),
              if ((record['server_annotation']
                      as Map?)?['annotation_confirmed'] ==
                  true)
                const Text('網站已有人工確認結果；詳細區間由研究者管理。'),
              if (record['file_error'] != null)
                Text(record['file_error'].toString()),
              if (gateway != null && record['file_name'] != null)
                TextButton(
                  onPressed: () async {
                    try {
                      await gateway!.shareCollection(
                        record['session_id'] as String,
                      );
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text(userError(e))));
                      }
                    }
                  },
                  child: const Text('匯出整次錄製與研究資訊'),
                ),
              if (gateway != null && record['file_name'] != null)
                TextButton(
                  onPressed: () async {
                    try {
                      await gateway!.share(record['file_name'] as String);
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text(userError(e))));
                      }
                    }
                  },
                  child: const Text('分享原始 CSV'),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class UserRecordingScreen extends StatefulWidget {
  const UserRecordingScreen({
    super.key,
    required this.gateway,
    required this.api,
    required this.contextData,
  });
  final WatchSensorGateway gateway;
  final UserAccountApi api;
  final Map<String, dynamic> contextData;
  @override
  State<UserRecordingScreen> createState() => _UserRecordingScreenState();
}

class _UserRecordingScreenState extends State<UserRecordingScreen> {
  String? id, error;
  bool busy = true, recording = false, finishing = false;
  int count = 0, gaps = 0;
  int? lastSequence;
  DateTime? first, last;
  List<Map<String, dynamic>> preview = [];
  StreamSubscription<Map<String, dynamic>>? sub;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    sub = widget.gateway.events.listen(
      (e) {
        if (!mounted) return;
        if (e['type'] == 'samples' && e['sessionID'] == id) {
          setState(() {
            for (final row in e['samples'] as List) {
              final r = Map<String, dynamic>.from(row as Map),
                  seq = (row['sequence'] as num).toInt();
              if (lastSequence != null && seq <= lastSequence!) {
                continue;
              }
              gaps += seq - (lastSequence == null ? 0 : lastSequence! + 1);
              lastSequence = seq;
              preview.add(r);
              count++;
            }
            if (preview.length > 100) {
              preview.removeRange(0, preview.length - 100);
            }
            if (preview.isNotEmpty) {
              first ??= DateTime.fromMillisecondsSinceEpoch(
                ((preview.first['timestamp'] as num) * 1000).round(),
              );
              last = DateTime.now();
            }
          });
        }
        if (e['type'] == 'watchState' &&
            (e['state'] as Map)['sessionID'] == id &&
            (e['state'] as Map)['recording'] == false &&
            recording) {
          recording = false;
          final reason = (e['state'] as Map)['stop_reason'];
          _finish(
            reason is String && reason.isNotEmpty ? reason : 'watch_stopped',
          );
        }
      },
      onError: (Object e) {
        if (mounted) setState(() => error = userError(e));
      },
    );
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _start();
  }

  @override
  void dispose() {
    timer?.cancel();
    sub?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final r = await widget.gateway.start();
      id = r.sessionId;
      recording = true;
      if (r.alreadyRecording) {
        setState(() => error = '手錶已有錄製；不套用目前帳號或設定。');
      } else {
        await widget.api.saveRecord({
          ...widget.contextData,
          'session_id': id,
          'collection_id': id,
          'created_unix_s': DateTime.now().millisecondsSinceEpoch / 1000,
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = userError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _finish(String reason) async {
    if (id == null || finishing) return;
    finishing = true;
    try {
      await widget.api.request('local-stop', {
        'session_id': id,
        'stop_reason': reason,
      });
    } catch (e) {
      if (mounted) setState(() => error = '已停止；資料保留。${userError(e)}');
    }
    if (mounted) {
      setState(() {
        recording = false;
        if (reason != 'user_stop' && reason != 'trial_duration') {
          error = '錄製中斷：${_stopReason(reason)}。已收集的資料會保存與上傳備份；這次錄製尚未正常完成。';
        }
      });
      if (reason == 'user_stop' || reason == 'trial_duration') {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context);
        });
      }
    }
  }

  Future<void> _stop() async {
    setState(() => busy = true);
    try {
      await widget.gateway.stop(sessionId: id);
      recording = false;
      await _finish('user_stop');
    } catch (e) {
      if (mounted) setState(() => error = userError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !recording,
    child: Scaffold(
      appBar: AppBar(title: const Text('記錄抽菸')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: busy
                ? null
                : recording
                ? _stop
                : () => Navigator.pop(context),
            child: Text(recording ? '結束並保存' : '返回'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            first == null
                ? '00:00'
                : '${DateTime.now().difference(first!).inMinutes.toString().padLeft(2, '0')}:${(DateTime.now().difference(first!).inSeconds % 60).toString().padLeft(2, '0')}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 52),
          ),
          const Text('使用者自行記錄 · 非模型辨識'),
          Text(recording ? 'Apple Watch 六軸錄製中' : '等待啟動或已停止'),
          if (last == null || DateTime.now().difference(last!).inSeconds > 3)
            const Text('尚無最新資料，請保持手錶畫面開啟；離線資料保存在手錶。'),
          if (error != null) ErrorCard(message: error!),
          if (busy) const LinearProgressIndicator(),
          ExpansionTile(
            title: const Text('資料詳情'),
            children: [
              Text('收到 $count samples · 即時缺口 $gaps · 目標 20 Hz'),
              const Text('ACC · m/s²'),
              SizedBox(
                height: 140,
                width: double.infinity,
                child: CustomPaint(
                  painter: UserSignalPainter(List.of(preview), false),
                ),
              ),
              const Text('GYR · deg/s'),
              SizedBox(
                height: 140,
                width: double.infinity,
                child: CustomPaint(
                  painter: UserSignalPainter(List.of(preview), true),
                ),
              ),
              const Text('X 橘 · Y 藍 · Z 綠；橫軸為時間'),
              for (final axis in ['ax', 'ay', 'az', 'gx', 'gy', 'gz'])
                Text(
                  '$axis: ${preview.isEmpty ? '—' : preview.last[axis]} ${axis.startsWith('a') ? 'm/s²' : 'deg/s'}',
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class UserSignalPainter extends CustomPainter {
  UserSignalPainter(this.rows, this.gyro);
  final List<Map<String, dynamic>> rows;
  final bool gyro;
  @override
  void paint(Canvas c, Size size) {
    final axes = gyro ? ['gx', 'gy', 'gz'] : ['ax', 'ay', 'az'];
    c.drawRect(Offset.zero & size, Paint()..color = const Color(0xfffff5f1));
    if (rows.length < 2) return;
    double min = double.infinity, max = double.negativeInfinity;
    for (final r in rows) {
      for (final a in axes) {
        final v = (r[a] as num).toDouble();
        if (v < min) min = v;
        if (v > max) max = v;
      }
    }
    if (min == max) {
      min -= 1;
      max += 1;
    }
    final duration =
        (rows.last['timestamp'] as num).toDouble() -
        (rows.first['timestamp'] as num).toDouble();
    if (duration <= 0) return;
    final colors = [Colors.deepOrange, Colors.blue, Colors.teal];
    for (var a = 0; a < 3; a++) {
      final p = Path();
      for (var i = 0; i < rows.length; i++) {
        final x =
            ((rows[i]['timestamp'] as num).toDouble() -
                (rows.first['timestamp'] as num).toDouble()) /
            duration *
            size.width;
        final y =
            size.height -
            10 -
            ((rows[i][axes[a]] as num).toDouble() - min) /
                (max - min) *
                (size.height - 20);
        if (i == 0) {
          p.moveTo(x, y);
        } else {
          p.lineTo(x, y);
        }
      }
      c.drawPath(
        p,
        Paint()
          ..color = colors[a]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant UserSignalPainter old) => true;
}
