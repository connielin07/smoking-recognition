import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'research.dart';
import 'watch_motion.dart';
import 'watch_screens.dart';

const researchOrange = Color(0xfff58b66);
const researchBackground = Color(0xfffff5f1);
const researchInk = Color(0xff453e3a);

ThemeData researchTheme() => ThemeData(
  useMaterial3: true,
  scaffoldBackgroundColor: researchBackground,
  colorScheme: ColorScheme.fromSeed(seedColor: researchOrange)
      .copyWith(primary: researchOrange, surface: Colors.white),
  appBarTheme: const AppBarTheme(
    backgroundColor: researchBackground,
    foregroundColor: researchInk,
    centerTitle: true,
    elevation: 0,
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 0,
    margin: const EdgeInsets.symmetric(vertical: 6),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(48, 48),
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  ),
  navigationBarTheme: const NavigationBarThemeData(
    backgroundColor: Colors.white,
    indicatorColor: Color(0xffffe4d9),
  ),
);

String displayTime(DateTime? value) =>
    value == null ? '等待完整檔案' : value.toLocal().toString().split('.').first;
String userError(Object value) => value is PlatformException
    ? value.message ?? '操作失敗，請重試'
    : value.toString().replaceFirst('Bad state: ', '');

class ResearchShell extends StatefulWidget {
  const ResearchShell({super.key, this.gateway, this.demoBuilder});
  final WatchSensorGateway? gateway;
  final WidgetBuilder? demoBuilder;
  @override
  State<ResearchShell> createState() => _ResearchShellState();
}

class _ResearchShellState extends State<ResearchShell> {
  int tab = 0;
  ResearchProfile profile = const ResearchProfile();
  List<ResearchSession> records = [];
  Map<String, dynamic> watch = {};
  bool busy = false, refreshRequested = false;
  String? error;
  StreamSubscription<Map<String, dynamic>>? subscription;
  static const profileKey = 'research_profile_v1';
  @override
  void initState() {
    super.initState();
    _loadProfile();
    subscription = widget.gateway?.events.listen(
      (event) {
        if (['file', 'status', 'watchState'].contains(event['type'])) {
          _refresh();
        }
        if (event['type'] == 'error' && mounted) {
          setState(() => error = event['message'] as String?);
        }
      },
      onError: (Object e) {
        if (mounted) setState(() => error = userError(e));
      },
    );
    _refresh();
  }

  Future<void> _loadProfile() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(profileKey);
      if (raw != null && mounted) {
        setState(
          () => profile = ResearchProfile.fromJson(
            Map<String, dynamic>.from(jsonDecode(raw) as Map),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = '設定讀取失敗：${userError(e)}');
    }
  }

  Future<void> _saveProfile(ResearchProfile value) async {
    final ok = await (await SharedPreferences.getInstance()).setString(
      profileKey,
      value.encode(),
    );
    if (!ok) throw StateError('設定儲存失敗，請重試。');
    if (mounted) setState(() => profile = value);
  }

  Future<void> _refresh() async {
    if (widget.gateway == null) return;
    if (busy) {
      refreshRequested = true;
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final state = await widget.gateway!.status();
      final items = await widget.gateway!.researchSessions();
      if (mounted) {
        setState(() {
          watch = state;
          records = items;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = userError(e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (refreshRequested) {
          refreshRequested = false;
          await _refresh();
        }
      }
    }
  }

  Future<void> _collect() async {
    if (widget.gateway == null) {
      if (widget.demoBuilder != null) {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: widget.demoBuilder!),
        );
      }
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ResearchSetupScreen(
          gateway: widget.gateway!,
          profile: profile,
          onProfile: _saveProfile,
        ),
      ),
    );
    await _refresh();
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(['動作資料收集', '研究紀錄', '研究設定'][tab]),
      actions: [
        if (tab != 2 && widget.gateway != null)
          IconButton(
            onPressed: busy ? null : _refresh,
            tooltip: '重新整理',
            icon: const Icon(Icons.refresh),
          ),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (index) {
        setState(() => tab = index);
        if (index != 2) _refresh();
      },
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.sensors_outlined),
          selectedIcon: Icon(Icons.sensors),
          label: '收集',
        ),
        NavigationDestination(
          icon: Icon(Icons.folder_outlined),
          selectedIcon: Icon(Icons.folder),
          label: '紀錄',
        ),
        NavigationDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person),
          label: '設定',
        ),
      ],
    ),
    body: SafeArea(
      child: tab == 2
          ? ResearchProfileForm(
              key: ValueKey(profile.encode()),
              initial: profile,
              onSave: _saveProfile,
            )
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  if (busy) const LinearProgressIndicator(),
                  if (error != null) ErrorCard(message: error!),
                  if (widget.gateway == null)
                    const ResearchCard(child: Text('示範模式 · 模擬資料不會存入研究紀錄。')),
                  if (tab == 0) ...[
                    ResearchCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const CircleAvatar(
                            radius: 28,
                            backgroundColor: Color(0xffffe8dc),
                            child: Icon(
                              Icons.person_outline,
                              color: researchOrange,
                              size: 32,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            '研究參與者',
                            style: TextStyle(color: Colors.black54),
                          ),
                          Text(
                            profile.participantId.isEmpty
                                ? '尚未設定匿名編號'
                                : profile.participantId,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '慣用手：${researchHands[profile.dominantHand] ?? "未設定"} · 配戴手：${researchHands[profile.wearingWrist] ?? "未設定"}',
                          ),
                          TextButton(
                            onPressed: () => setState(() => tab = 2),
                            child: const Text('編輯研究設定'),
                          ),
                        ],
                      ),
                    ),
                    ResearchCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Apple Watch',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          StatusLine(
                            label: '已配對',
                            available: watch['paired'] == true,
                          ),
                          StatusLine(
                            label: 'Watch App 已安裝',
                            available: watch['installed'] == true,
                          ),
                          StatusLine(
                            label: '即時連線',
                            available: watch['reachable'] == true,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            '請在手錶開啟腕部動作記錄。配對與安裝請使用 iPhone 的 Watch App。',
                            style: TextStyle(color: Colors.black54),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: busy ? null : _collect,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(widget.gateway == null ? '開啟模擬示範' : '開始收集動作'),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '一次錄製一種動作與姿勢。結束後確認標注，再匯出 CSV。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.black54),
                    ),
                  ] else ...[
                    Text(
                      '${records.length} 段錄製',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (records.isEmpty)
                      const ResearchCard(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 28),
                          child: Column(
                            children: [
                              Icon(
                                Icons.folder_open,
                                size: 48,
                                color: researchOrange,
                              ),
                              SizedBox(height: 12),
                              Text('尚無研究紀錄'),
                              SizedBox(height: 6),
                              Text('完成錄製後，資料與標注會出現在這裡。'),
                            ],
                          ),
                        ),
                      ),
                    ...records.map(
                      (record) => Card(
                        child: ListTile(
                          contentPadding: const EdgeInsets.all(16),
                          leading: const Icon(
                            Icons.description_outlined,
                            color: researchOrange,
                          ),
                          title: Text(record.activityName),
                          subtitle: Text(
                            '${record.participantId.isEmpty ? "待填研究編號" : record.participantId}\n${displayTime(record.startedAt)}\n${record.stateLabel}${record.storageError == null ? "" : " · 標注儲存異常"}',
                          ),
                          isThreeLine: true,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ResearchDetailScreen(
                                  gateway: widget.gateway!,
                                  initial: record,
                                ),
                              ),
                            );
                            await _refresh();
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    ),
  );
}

class ResearchCard extends StatelessWidget {
  const ResearchCard({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(20), child: child),
  );
}

class ErrorCard extends StatelessWidget {
  const ErrorCard({super.key, required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => ResearchCard(
    child: Text(message, style: const TextStyle(color: Color(0xffbd493b))),
  );
}

class StatusLine extends StatelessWidget {
  const StatusLine({super.key, required this.label, required this.available});
  final String label;
  final bool available;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Icon(
          available ? Icons.check_circle_outline : Icons.info_outline,
          size: 20,
          color: available ? Colors.teal : researchOrange,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(label)),
        Text(
          available ? '可用' : '未就緒',
          style: const TextStyle(color: Colors.black54),
        ),
      ],
    ),
  );
}

class ResearchProfileForm extends StatefulWidget {
  const ResearchProfileForm({
    super.key,
    required this.initial,
    required this.onSave,
  });
  final ResearchProfile initial;
  final Future<void> Function(ResearchProfile) onSave;
  @override
  State<ResearchProfileForm> createState() => _ResearchProfileFormState();
}

class _ResearchProfileFormState extends State<ResearchProfileForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController participant;
  late String dominant, wrist;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    participant = TextEditingController(text: widget.initial.participantId);
    dominant = widget.initial.dominantHand;
    wrist = widget.initial.wearingWrist;
  }

  @override
  void dispose() {
    participant.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Form(
    key: form,
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '匿名研究設定',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text('使用研究編號，例如 P001，不需要真實姓名。'),
        const SizedBox(height: 20),
        TextFormField(
          controller: participant,
          decoration: const InputDecoration(labelText: 'Participant ID'),
          validator: requiredText,
        ),
        const SizedBox(height: 16),
        researchDropdown(
          '慣用手',
          dominant,
          researchHands,
          (v) => setState(() => dominant = v),
        ),
        const SizedBox(height: 16),
        researchDropdown(
          '配戴手',
          wrist,
          researchHands,
          (v) => setState(() => wrist = v),
        ),
        const SizedBox(height: 20),
        if (error != null) ErrorCard(message: error!),
        FilledButton(
          onPressed: busy
              ? null
              : () async {
                  if (!form.currentState!.validate()) return;
                  setState(() {
                    busy = true;
                    error = null;
                  });
                  try {
                    await widget.onSave(
                      ResearchProfile(
                        participantId: participant.text.trim(),
                        dominantHand: dominant,
                        wearingWrist: wrist,
                      ),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('研究設定已儲存')));
                    }
                  } catch (e) {
                    if (mounted) setState(() => error = userError(e));
                  } finally {
                    if (mounted) setState(() => busy = false);
                  }
                },
          child: const Text('儲存設定'),
        ),
      ],
    ),
  );
}

String? requiredText(String? text) =>
    text == null || text.trim().isEmpty ? '請填寫此欄位' : null;
Widget researchDropdown(
  String label,
  String value,
  Map<String, String> options,
  ValueChanged<String> onChange,
) => DropdownButtonFormField<String>(
  key: ValueKey('field-$label'),
  initialValue: options.containsKey(value) ? value : null,
  decoration: InputDecoration(labelText: label),
  isExpanded: true,
  items: options.entries
      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
      .toList(),
  onChanged: (v) {
    if (v != null) onChange(v);
  },
  validator: (v) => v == null ? '請選擇$label' : null,
);

class ResearchSetupScreen extends StatelessWidget {
  const ResearchSetupScreen({
    super.key,
    required this.gateway,
    required this.profile,
    required this.onProfile,
  });
  final WatchSensorGateway gateway;
  final ResearchProfile profile;
  final Future<void> Function(ResearchProfile) onProfile;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('錄製前設定')),
    body: SafeArea(
      child: ResearchAnnotationForm(
        initial: ResearchSession(
          id: '',
          participantId: profile.participantId,
          dominantHand: profile.dominantHand,
          wearingWrist: profile.wearingWrist,
        ),
        afterRecording: false,
        onSave: (draft) async {
          await onProfile(
            ResearchProfile(
              participantId: draft.participantId,
              dominantHand: draft.dominantHand,
              wearingWrist: draft.wearingWrist,
            ),
          );
          if (!context.mounted) return;
          final result = await Navigator.push<ResearchSession>(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  WatchLiveScreen(gateway: gateway, researchDraft: draft),
            ),
          );
          if (result != null && context.mounted) {
            await Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                builder: (_) => ResearchDetailScreen(
                  gateway: gateway,
                  initial: result,
                  confirmOnOpen: true,
                ),
              ),
            );
          }
        },
      ),
    ),
  );
}

class ResearchDetailScreen extends StatefulWidget {
  const ResearchDetailScreen({
    super.key,
    required this.gateway,
    required this.initial,
    this.confirmOnOpen = false,
  });
  final WatchSensorGateway gateway;
  final ResearchSession initial;
  final bool confirmOnOpen;
  @override
  State<ResearchDetailScreen> createState() => _ResearchDetailScreenState();
}

class _ResearchDetailScreenState extends State<ResearchDetailScreen> {
  late ResearchSession record;
  String? error;
  bool busy = false, editing = false;
  StreamSubscription<Map<String, dynamic>>? subscription;
  @override
  void initState() {
    super.initState();
    record = widget.initial;
    editing = widget.confirmOnOpen;
    subscription = widget.gateway.events.listen(
      (event) {
        if (event['type'] == 'file') _refresh();
      },
      onError: (Object e) {
        if (mounted) setState(() => error = userError(e));
      },
    );
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final records = await widget.gateway.researchSessions();
      final matching = records.where((r) => r.id == record.id);
      if (matching.isNotEmpty && mounted) {
        var value = matching.first;
        // Keep the visible unsaved draft when storage failed at recording start.
        if (value.participantId.isEmpty && record.participantId.isNotEmpty) {
          value = value.annotated(
            profile: ResearchProfile(
              participantId: record.participantId,
              dominantHand: record.dominantHand,
              wearingWrist: record.wearingWrist,
            ),
            activity: record.activity,
            description: record.activityDescription,
            posture: record.posture,
            quality: record.quality,
            notes: record.notes,
            simulatedCount: record.simulatedCount,
            confirmed: record.confirmed,
          );
        }
        setState(() => record = value);
      }
    } catch (e) {
      if (mounted) setState(() => error = userError(e));
    }
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  Future<void> _save(ResearchSession annotation) async {
    await widget.gateway.saveResearch(annotation);
    if (mounted) {
      setState(() {
        record = annotation;
        editing = false;
        error = null;
      });
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(editing ? '確認研究標注' : '錄製詳情'),
      actions: [
        IconButton(
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
          tooltip: '重新整理',
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ResearchCard(
              child: Row(
                children: [
                  Icon(
                    record.hasFile
                        ? Icons.check_circle_outline
                        : Icons.hourglass_top,
                    color: researchOrange,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      record.fileError != null
                          ? '檔案需檢查'
                          : record.hasUsableFile
                          ? '完整檔案已收到'
                          : '等待檔案 · 可先保存標注',
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: editing
                ? ResearchAnnotationForm(
                    initial: record,
                    afterRecording: true,
                    onSave: _save,
                  )
                : ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (error != null) ErrorCard(message: error!),
                      if (record.storageError != null)
                        ErrorCard(message: record.storageError!),
                      if (record.fileError != null)
                        ErrorCard(message: record.fileError!),
                      ResearchCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              record.activityName,
                              style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              '研究編號：${record.participantId.isEmpty ? "待填" : record.participantId}',
                            ),
                            Text(
                              '姿勢：${researchPostures[record.posture] ?? "待填"}',
                            ),
                            Text(
                              '慣用手：${researchHands[record.dominantHand] ?? "待填"} · 配戴手：${researchHands[record.wearingWrist] ?? "待填"}',
                            ),
                            Text(
                              '品質：${researchQualities[record.quality] ?? "尚未確認"}',
                            ),
                            Text('標注：${record.confirmed ? "已確認" : "待標注"}'),
                            if (record.activity == 'other')
                              Text('活動描述：${record.activityDescription}'),
                            if (record.activity == 'simulated_straw')
                              Text(
                                '人工確認模擬次數：${record.simulatedCount?.toString() ?? "未知"}',
                              ),
                            if (record.notes.isNotEmpty)
                              Text('備註：${record.notes}'),
                          ],
                        ),
                      ),
                      ResearchCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '完整錄製資料',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text('開始：${displayTime(record.startedAt)}'),
                            Text(
                              '時長：${record.duration?.toStringAsFixed(2) ?? "—"} 秒',
                            ),
                            Text(
                              '樣本數：${record.hasUsableFile ? record.sampleCount : "—"}',
                            ),
                            Text(
                              '實測取樣率：${record.samplingHz?.toStringAsFixed(3) ?? "—"} Hz',
                            ),
                            Text(
                              'RAW sequence 缺口：${record.hasUsableFile ? record.sequenceGaps : "—"}',
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              '標注涵蓋整段錄製的首末樣本時間。ACC 含重力，GYR 為旋轉角速度。',
                              style: TextStyle(color: Colors.black54),
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              record.id,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () => setState(() => editing = true),
                        child: Text(record.confirmed ? '編輯標注' : '補完與確認標注'),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: busy || !record.canExport
                            ? null
                            : () async {
                                setState(() {
                                  busy = true;
                                  error = null;
                                });
                                try {
                                  await widget.gateway.shareResearch(record);
                                } catch (e) {
                                  if (mounted) {
                                    setState(() => error = userError(e));
                                  }
                                } finally {
                                  if (mounted) setState(() => busy = false);
                                }
                              },
                        icon: const Icon(Icons.ios_share),
                        label: const Text('分享三個研究 CSV'),
                      ),
                      if (!record.canExport)
                        const Padding(
                          padding: EdgeInsets.only(top: 10),
                          child: Text(
                            '完整檔案收到且標注已確認後，才能匯出研究資料。',
                            textAlign: TextAlign.center,
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    ),
  );
}

class ResearchAnnotationForm extends StatefulWidget {
  const ResearchAnnotationForm({
    super.key,
    required this.initial,
    required this.afterRecording,
    required this.onSave,
  });
  final ResearchSession initial;
  final bool afterRecording;
  final Future<void> Function(ResearchSession) onSave;
  @override
  State<ResearchAnnotationForm> createState() => _ResearchAnnotationFormState();
}

class _ResearchAnnotationFormState extends State<ResearchAnnotationForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController participant, description, notes, count;
  late String dominant, wrist, activity, posture, quality;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    participant = TextEditingController(text: r.participantId);
    description = TextEditingController(text: r.activityDescription);
    notes = TextEditingController(text: r.notes);
    count = TextEditingController(text: r.simulatedCount?.toString() ?? '');
    dominant = r.dominantHand;
    wrist = r.wearingWrist;
    activity = r.activity;
    posture = r.posture;
    quality = r.quality;
  }

  @override
  void dispose() {
    for (final controller in [participant, description, notes, count]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Form(
    key: form,
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          widget.afterRecording ? '這段錄製做了什麼？' : '準備收集動作',
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text('一段錄製限一種活動與姿勢。抽吸管模擬不代表真實吸菸。'),
        const SizedBox(height: 20),
        TextFormField(
          controller: participant,
          decoration: const InputDecoration(
            labelText: 'Participant ID',
            hintText: '例如 P001',
          ),
          validator: requiredText,
        ),
        const SizedBox(height: 16),
        researchDropdown(
          '慣用手',
          dominant,
          researchHands,
          (v) => setState(() => dominant = v),
        ),
        const SizedBox(height: 16),
        researchDropdown(
          '配戴手',
          wrist,
          researchHands,
          (v) => setState(() => wrist = v),
        ),
        const SizedBox(height: 16),
        researchDropdown(
          '活動',
          activity,
          researchActivities,
          (v) => setState(() => activity = v),
        ),
        if (activity == 'other') ...[
          const SizedBox(height: 16),
          TextFormField(
            controller: description,
            decoration: const InputDecoration(labelText: '其他活動描述'),
            validator: requiredText,
          ),
        ],
        const SizedBox(height: 16),
        researchDropdown(
          '姿勢',
          posture,
          researchPostures,
          (v) => setState(() => posture = v),
        ),
        if (widget.afterRecording) ...[
          const SizedBox(height: 16),
          researchDropdown('流程品質', quality == 'pending' ? '' : quality, const {
            'conforming': '符合流程',
            'nonconforming': '不符合流程',
          }, (v) => setState(() => quality = v)),
          if (activity == 'simulated_straw') ...[
            const SizedBox(height: 16),
            TextFormField(
              controller: count,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '人工確認模擬抽吸次數',
                hintText: '未知請留空',
              ),
              validator: (v) =>
                  v == null ||
                      v.trim().isEmpty ||
                      (int.tryParse(v.trim()) != null &&
                          int.parse(v.trim()) >= 0)
                  ? null
                  : '請填非負整數，未知請留空',
            ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            controller: notes,
            maxLines: 3,
            decoration: const InputDecoration(labelText: '備註／不符合流程的原因'),
            validator: (v) =>
                quality == 'nonconforming' ? requiredText(v) : null,
          ),
        ],
        const SizedBox(height: 20),
        if (error != null) ErrorCard(message: error!),
        FilledButton(
          onPressed: busy
              ? null
              : () async {
                  if (!form.currentState!.validate()) return;
                  FocusScope.of(context).unfocus();
                  final result = widget.initial.annotated(
                    profile: ResearchProfile(
                      participantId: participant.text.trim(),
                      dominantHand: dominant,
                      wearingWrist: wrist,
                    ),
                    activity: activity,
                    description: activity == 'other'
                        ? description.text.trim()
                        : '',
                    posture: posture,
                    quality: widget.afterRecording ? quality : 'pending',
                    notes: notes.text.trim(),
                    simulatedCount: activity == 'simulated_straw'
                        ? int.tryParse(count.text.trim())
                        : null,
                    confirmed: widget.afterRecording,
                  );
                  setState(() {
                    busy = true;
                    error = null;
                  });
                  try {
                    await widget.onSave(result);
                  } catch (e) {
                    if (mounted) setState(() => error = userError(e));
                  } finally {
                    if (mounted) setState(() => busy = false);
                  }
                },
          child: Text(
            busy
                ? '處理中…'
                : widget.afterRecording
                ? '確認並儲存標注'
                : '開始錄製',
          ),
        ),
        const SizedBox(height: 24),
      ],
    ),
  );
}
