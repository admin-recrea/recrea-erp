import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/constants/app_theme.dart';

class RecreaNotificationItem {
  final String id;
  final String title;
  final String subtitle;
  final String category; // 'comunicado', 'anotacion', 'recordatorio', 'pago', 'evento', 'retraso', 'matricula'
  final String route;
  final DateTime timestamp;
  final bool isUrgent;

  const RecreaNotificationItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.route,
    required this.timestamp,
    this.isUrgent = false,
  });

  IconData get icon {
    switch (category) {
      case 'comunicado':
        return Icons.campaign_rounded;
      case 'anotacion':
        return Icons.child_care_rounded;
      case 'recordatorio':
        return Icons.notifications_active_rounded;
      case 'pago':
        return Icons.receipt_long_rounded;
      case 'evento':
        return Icons.event_available_rounded;
      case 'retraso':
        return Icons.directions_run_rounded;
      case 'matricula':
        return Icons.folder_shared_rounded;
      default:
        return Icons.notifications_rounded;
    }
  }

  Color get color {
    switch (category) {
      case 'comunicado':
      case 'recordatorio':
        return RecreaTheme.rosa;
      case 'anotacion':
      case 'matricula':
        return RecreaTheme.turquesa;
      case 'pago':
        return isUrgent ? RecreaTheme.rosa : RecreaTheme.verde;
      case 'evento':
        return RecreaTheme.verde;
      case 'retraso':
        return RecreaTheme.amarillo;
      default:
        return RecreaTheme.turquesa;
    }
  }
}

class NotificationBellButton extends StatefulWidget {
  final String role;
  const NotificationBellButton({super.key, required this.role});

  @override
  State<NotificationBellButton> createState() => _NotificationBellButtonState();
}

class _NotificationBellButtonState extends State<NotificationBellButton> {
  final _supabase = Supabase.instance.client;
  static final Set<String> _readNotificationIds = {};
  static final Set<String> _announcedToastIds = {};
  String _loadedPrefsUserId = '';

  List<RecreaNotificationItem> _notifications = [];
  bool _isLoading = false;
  Timer? _pollTimer;
  RealtimeChannel? _realtimeChannel;
  bool _initialLoadCompleted = false;

  Future<void> _ensurePersistedReadIdsLoaded(String userId) async {
    if (_loadedPrefsUserId != userId) {
      _readNotificationIds.clear();
      _announcedToastIds.clear();
      _loadedPrefsUserId = userId;
    }

    // 1. Cargamos siempre los IDs leídos guardados en la nube (Supabase Auth userMetadata),
    // para que funcione también en Modo Incógnito o al iniciar sesión en otro navegador/celular
    try {
      final meta = _supabase.auth.currentUser?.userMetadata;
      final cloudRead = meta?['read_notif_ids'];
      if (cloudRead is List) {
        for (final item in cloudRead) {
          if (item != null) {
            _readNotificationIds.add(item.toString());
          }
        }
      }
    } catch (_) {}

    // 2. Combinamos con SharedPreferences local como respaldo inmediato
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList('recrea_read_notifs_$userId') ?? [];
      _readNotificationIds.addAll(saved);
    } catch (_) {}
  }

  Future<void> _persistReadIdsForCurrentUser() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;

    // Limitamos a los últimos 250 IDs para mantener ligero el userMetadata
    final allList = _readNotificationIds.toList();
    final compactList = allList.length > 250
        ? allList.sublist(allList.length - 250)
        : allList;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'recrea_read_notifs_$userId',
        compactList,
      );
    } catch (_) {}

    // Persistimos en Supabase Auth userMetadata para sincronizar entre sesiones e incógnito
    try {
      await _supabase.auth.updateUser(
        UserAttributes(
          data: {
            'read_notif_ids': compactList,
          },
        ),
      );
    } catch (_) {}
  }

  void _markAsRead(String id) {
    _readNotificationIds.add(id);
    _persistReadIdsForCurrentUser();
  }

  void _markAllCurrentAsRead() {
    for (final n in _notifications) {
      _readNotificationIds.add(n.id);
    }
    _persistReadIdsForCurrentUser();
  }

  @override
  void initState() {
    super.initState();
    _fetchNotifications(isInitial: true);
    _setupRealtime();
    _pollTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) _fetchNotifications();
    });
  }

  @override
  void didUpdateWidget(covariant NotificationBellButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.role != widget.role && widget.role.isNotEmpty) {
      _initialLoadCompleted = false;
      _fetchNotifications(isInitial: true);
    }
  }

  void _setupRealtime() {
    try {
      _realtimeChannel = _supabase
          .channel('recrea_live_notifications_${DateTime.now().millisecondsSinceEpoch}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'agenda_entries',
            callback: (_) => _fetchNotifications(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'payments',
            callback: (_) => _fetchNotifications(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'calendar_events',
            callback: (_) => _fetchNotifications(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'agenda_reminders',
            callback: (_) => _fetchNotifications(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'agenda_signatures',
            callback: (_) => _fetchNotifications(),
          )
          .subscribe();
    } catch (_) {}
  }

  OverlayEntry? _activeToastEntry;
  Timer? _activeToastTimer;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _removeActiveToast();
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    super.dispose();
  }

  void _removeActiveToast() {
    _activeToastTimer?.cancel();
    _activeToastTimer = null;
    try {
      _activeToastEntry?.remove();
    } catch (_) {}
    _activeToastEntry = null;
  }

  int get _unreadCount =>
      _notifications.where((n) => !_readNotificationIds.contains(n.id)).length;

  Future<void> _fetchNotifications({bool isInitial = false}) async {
    final user = _supabase.auth.currentUser;
    final role = widget.role.trim().toLowerCase();
    if (user == null || role.isEmpty || role == 'none') return;

    if (isInitial && mounted) {
      setState(() => _isLoading = true);
    }

    try {
      await _ensurePersistedReadIdsLoaded(user.id);
      final List<RecreaNotificationItem> items = [];
      final now = DateTime.now();
      final todayStr = now.toIso8601String().split('T')[0];

      if (role == 'padre') {
        await _loadParentNotifications(user.id, todayStr, items);
      } else if (role == 'admin') {
        await _loadAdminNotifications(todayStr, items);
      } else if (role == 'maestra') {
        await _loadMaestraNotifications(user.id, todayStr, items);
      }

      items.sort((a, b) => b.timestamp.compareTo(a.timestamp));

      if (!mounted) return;

      if (_initialLoadCompleted) {
        for (final item in items) {
          if (!_announcedToastIds.contains(item.id) &&
              !_readNotificationIds.contains(item.id)) {
            _announcedToastIds.add(item.id);
            _showLiveNotificationBanner(item);
            break;
          }
        }
      } else {
        for (final item in items) {
          _announcedToastIds.add(item.id);
        }
        _initialLoadCompleted = true;
      }

      setState(() {
        _notifications = items;
      });
    } catch (_) {
    } finally {
      if (mounted && _isLoading) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _loadParentNotifications(
    String userId,
    String todayStr,
    List<RecreaNotificationItem> items,
  ) async {
    final results = await Future.wait<dynamic>([
      _supabase
          .from('student_parents')
          .select('student_id, students(first_names, last_names)')
          .eq('parent_id', userId),
      _supabase
          .from('agenda_entries')
          .select('*')
          .order('created_at', ascending: false)
          .limit(30),
      _supabase
          .from('agenda_signatures')
          .select('entry_id')
          .eq('parent_id', userId),
      _supabase
          .from('calendar_events')
          .select('*')
          .gte('event_date', todayStr)
          .order('event_date', ascending: true)
          .limit(10),
    ]);

    final relList = List<Map<String, dynamic>>.from(results[0] ?? []);
    final entries = List<Map<String, dynamic>>.from(results[1] ?? []);
    final signatures = List<Map<String, dynamic>>.from(results[2] ?? []);
    final events = List<Map<String, dynamic>>.from(results[3] ?? []);

    final signedEntryIds = signatures.map((s) => s['entry_id'].toString()).toSet();
    final Set<String> myStudentIds =
        relList.map((r) => r['student_id'].toString()).toSet();

    // Si el padre aún NO tiene hijos matriculados, no debe ver ninguna notificación escolar
    if (myStudentIds.isEmpty) {
      return;
    }

    // Consultamos los pagos de sus hijos para saber si ya tiene al menos 1 pago aprobado (Matrícula activa)
    List<Map<String, dynamic>> myPayments = [];
    bool isEnrollmentApproved = false;
    try {
      final payRes = await _supabase
          .from('payments')
          .select('*')
          .inFilter('student_id', myStudentIds.toList())
          .order('created_at', ascending: false)
          .limit(10);
      myPayments = List<Map<String, dynamic>>.from(payRes);
      isEnrollmentApproved = myPayments.any((p) => p['status'] == 'PAGADO');
    } catch (_) {}

    // Si aún no tiene aprobada su matrícula (!isEnrollmentApproved), SOLO le mostramos notificaciones de su voucher de pago
    // y ocultamos comunicados, anotaciones y eventos generales hasta que Dirección apruebe su matrícula
    if (!isEnrollmentApproved) {
      for (final p in myPayments) {
        final pId = p['id'].toString();
        final status = p['status']?.toString() ?? 'PENDIENTE';
        final concept = p['concept']?.toString() ?? 'Matrícula';
        final amount = p['amount']?.toString() ?? '0';
        final dtStr = p['validated_at']?.toString() ?? p['created_at']?.toString();
        final dt = dtStr != null ? DateTime.parse(dtStr).toLocal() : DateTime.now();

        if (status == 'RECHAZADO') {
          items.add(
            RecreaNotificationItem(
              id: 'pay_rej_$pId',
              title: 'Voucher Observado: $concept',
              subtitle: 'Por favor revisa y vuelve a adjuntar tu comprobante de S/ $amount.',
              category: 'pago',
              route: '/payments_parent',
              timestamp: dt,
              isUrgent: true,
            ),
          );
        } else if (status == 'PENDIENTE') {
          items.add(
            RecreaNotificationItem(
              id: 'pay_pend_$pId',
              title: 'Cobro Pendiente: $concept',
              subtitle: 'Monto por regularizar: S/ $amount. Toca para adjuntar tu voucher.',
              category: 'pago',
              route: '/payments_parent',
              timestamp: dt,
              isUrgent: true,
            ),
          );
        }
      }
      return;
    }

    // 1. Comunicados, Anotaciones y Recordatorios embebidos [REM:timestamp:targets]
    for (final e in entries) {
      final type = (e['type']?.toString() ?? '').trim().toLowerCase();
      final eId = e['id'].toString();
      final rawContent = e['content']?.toString() ?? '';
      final cleanContent = rawContent
          .replaceAll(RegExp(r'\[IMG:.*?\]'), '')
          .replaceAll(RegExp(r'\[REM:.*?\]'), '')
          .trim();
      final createdAt = e['created_at'] != null
          ? DateTime.parse(e['created_at'].toString()).toLocal()
          : DateTime.now();

      // Detectar si Admin/Maestra presionó "Notificar a todos" o "App" ([REM:ts:targets])
      final remMatch = RegExp(r'\[REM:(\d+):(.*?)\]').firstMatch(rawContent);
      if (remMatch != null && !signedEntryIds.contains(eId)) {
        final remTs = int.tryParse(remMatch.group(1) ?? '0') ?? 0;
        final targets = remMatch.group(2) ?? 'ALL';
        if (targets == 'ALL' || targets.isEmpty || targets.contains(userId)) {
          final remDt = remTs > 0
              ? DateTime.fromMillisecondsSinceEpoch(remTs)
              : DateTime.now();
          items.add(
            RecreaNotificationItem(
              id: 'rem_ping_${eId}_$remTs',
              title: 'Recordatorio de firma: ${e['title']}',
              subtitle: 'Por favor revisa y firma "${e['title']}" en tu Agenda.',
              category: 'recordatorio',
              route: '/agenda?entryId=$eId',
              timestamp: remDt,
              isUrgent: true,
            ),
          );
        }
      }

      if (type == 'recordatorio') {
        final targetParent = e['author']?.toString() ?? '';
        if (targetParent.isEmpty ||
            targetParent == 'ALL' ||
            targetParent.contains(userId)) {
          items.add(
            RecreaNotificationItem(
              id: 'rem_entry_$eId',
              title: 'Recordatorio de firma: ${e['title']}',
              subtitle: '${e['title']} • $cleanContent',
              category: 'recordatorio',
              route: '/agenda?entryId=$eId',
              timestamp: createdAt,
              isUrgent: true,
            ),
          );
        }
      } else if (type == 'comunicado') {
        final isSigned = signedEntryIds.contains(eId);
        items.add(
          RecreaNotificationItem(
            id: 'com_$eId',
            title: isSigned
                ? 'Comunicado firmado: ${e['title']}'
                : 'Se ha publicado un nuevo comunicado',
            subtitle: '${e['title']} • $cleanContent',
            category: 'comunicado',
            route: '/agenda?entryId=$eId',
            timestamp: createdAt,
            isUrgent: !isSigned,
          ),
        );
        if (isSigned) {
          _readNotificationIds.add('com_$eId');
        }
      } else if (type == 'anotacion') {
        final entryStId = e['student_id']?.toString() ?? '';
        if (entryStId.isEmpty ||
            myStudentIds.isEmpty ||
            myStudentIds.contains(entryStId)) {
          final isSigned = e['is_signed'] == true;
          if (isSigned) {
            final refStr =
                e['signed_at']?.toString() ?? e['created_at']?.toString();
            if (refStr != null && refStr.isNotEmpty) {
              try {
                final refDt = DateTime.parse(refStr).toLocal();
                if (DateTime.now().difference(refDt) >=
                    const Duration(hours: 24)) {
                  continue; // Ya pasaron 24h desde su firma: desaparece también de notificaciones
                }
              } catch (_) {}
            }
          }
          items.add(
            RecreaNotificationItem(
              id: 'ano_$eId',
              title: isSigned
                  ? 'Nota de Aula leída: ${e['title']}'
                  : 'Nueva Anotación / Conducta: ${e['title']}',
              subtitle: cleanContent,
              category: 'anotacion',
              route: '/agenda?entryId=$eId',
              timestamp: createdAt,
              isUrgent: !isSigned,
            ),
          );
          if (isSigned) {
            _readNotificationIds.add('ano_$eId');
          }
        }
      }
    }

    // 2. Recordatorios enviados por Dirección / Maestra ("Notificar a todos" o individual)
    try {
      final remRes = await _supabase
          .from('agenda_reminders')
          .select('id, entry_id, created_at')
          .eq('parent_id', userId)
          .order('created_at', ascending: false)
          .limit(10);
      for (final r in remRes) {
        final rId = r['id'].toString();
        final eId = r['entry_id']?.toString() ?? '';
        if (!signedEntryIds.contains(eId)) {
          // Buscar título del comunicado recordado
          final matchingEntry =
              entries.where((e) => e['id'].toString() == eId).toList();
          final entryTitle = matchingEntry.isNotEmpty
              ? matchingEntry.first['title']?.toString() ?? 'Comunicado Oficial'
              : 'Comunicado Oficial';
          final createdAt = r['created_at'] != null
              ? DateTime.parse(r['created_at'].toString()).toLocal()
              : DateTime.now();
          items.add(
            RecreaNotificationItem(
              id: 'rem_$rId',
              title: 'Recordatorio de firma: $entryTitle',
              subtitle: 'Por favor revisa y firma "$entryTitle" en tu Agenda.',
              category: 'recordatorio',
              route: '/agenda?entryId=$eId',
              timestamp: createdAt,
              isUrgent: true,
            ),
          );
        }
      }
    } catch (_) {}

    // 3. Estado de Pagos de todos los hijos vinculados
    for (final p in myPayments) {
      final pId = p['id'].toString();
      final status = p['status']?.toString() ?? 'PENDIENTE';
      final concept = p['concept']?.toString() ?? 'Pensión';
      final amount = p['amount']?.toString() ?? '0';
      final dtStr = p['validated_at']?.toString() ?? p['created_at']?.toString();
      final dt = dtStr != null ? DateTime.parse(dtStr).toLocal() : DateTime.now();

      if (status == 'PENDIENTE') {
        items.add(
          RecreaNotificationItem(
            id: 'pay_pend_$pId',
            title: 'Cobro Pendiente: $concept',
            subtitle: 'Monto por regularizar: S/ $amount. Toca para adjuntar tu voucher.',
            category: 'pago',
            route: '/payments_parent',
            timestamp: dt,
            isUrgent: true,
          ),
        );
      } else if (status == 'RECHAZADO') {
        items.add(
          RecreaNotificationItem(
            id: 'pay_rej_$pId',
            title: 'Voucher Observado: $concept',
            subtitle: 'Por favor revisa y vuelve a adjuntar tu comprobante de S/ $amount.',
            category: 'pago',
            route: '/payments_parent',
            timestamp: dt,
            isUrgent: true,
          ),
        );
      } else if (status == 'PAGADO') {
        items.add(
          RecreaNotificationItem(
            id: 'pay_ok_$pId',
            title: '¡Pago Validado!: $concept',
            subtitle: 'Tu comprobante por S/ $amount fue aprobado. Puedes descargar tu recibo PDF.',
            category: 'pago',
            route: '/payments_parent',
            timestamp: dt,
          ),
        );
      }
    }

    // 4. Próximos Eventos para Padres / Todos (incluye "Falta 1 día para que venza la fecha de pago")
    final todayDateOnly =
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

    final dueDayThisMonth = DateTime(todayDateOnly.year, todayDateOnly.month, 5);
    final daysUntilMonthlyDue = dueDayThisMonth.difference(todayDateOnly).inDays;
    if (daysUntilMonthlyDue == 1) {
      items.add(
        RecreaNotificationItem(
          id: 'due_monthly_${todayDateOnly.year}_${todayDateOnly.month}',
          title: 'Falta 1 día para que venza la fecha de pago',
          subtitle: 'Recuerda regularizar la pensión mensual antes del día 05 en la sección Pagos.',
          category: 'pago',
          route: '/payments_parent',
          timestamp: DateTime.now(),
          isUrgent: true,
        ),
      );
    }

    for (final ev in events) {
      final aud = (ev['target_audience']?.toString() ?? 'todos').toLowerCase();
      if (aud == 'todos' || aud == 'padres') {
        final evId = ev['id'].toString();
        final evDate = DateTime.parse(ev['event_date'].toString());
        final evDateOnly = DateTime(evDate.year, evDate.month, evDate.day);
        final daysLeft = evDateOnly.difference(todayDateOnly).inDays;
        final dateFormatted = DateFormat('dd/MM/yyyy').format(evDate);
        final isPaymentEvent =
            (ev['category']?.toString() ?? '').toLowerCase() == 'pago';

        if (isPaymentEvent && daysLeft == 1) {
          items.add(
            RecreaNotificationItem(
              id: 'ev_due_$evId',
              title: 'Falta 1 día para que venza la fecha de pago',
              subtitle: '${ev['title']} vence mañana ($dateFormatted). Toca para subir tu voucher.',
              category: 'pago',
              route: '/payments_parent',
              timestamp: DateTime.now(),
              isUrgent: true,
            ),
          );
        } else {
          items.add(
            RecreaNotificationItem(
              id: 'ev_$evId',
              title: isPaymentEvent
                  ? 'Fecha de Pago ($dateFormatted): ${ev['title']}'
                  : 'Evento: ${ev['title']}',
              subtitle:
                  'Programado para el $dateFormatted • ${ev['description'] ?? 'Ver en calendario'}',
              category: isPaymentEvent ? 'pago' : 'evento',
              route: isPaymentEvent ? '/payments_parent' : '/calendar',
              timestamp: evDate,
              isUrgent: isPaymentEvent && daysLeft == 0,
            ),
          );
        }
      }
    }
  }

  // NOTIFICACIONES ADMIN: SOLO PAGOS, EVENTOS Y MATRÍCULA (SIN AVISOS DE RETRASO)
  Future<void> _loadAdminNotifications(
    String todayStr,
    List<RecreaNotificationItem> items,
  ) async {
    final results = await Future.wait<dynamic>([
      _supabase
          .from('payments')
          .select('*, students(first_names, last_names)')
          .eq('status', 'EN_REVISION')
          .order('created_at', ascending: false),
      _supabase
          .from('calendar_events')
          .select('*')
          .gte('event_date', todayStr)
          .order('event_date', ascending: true)
          .limit(8),
      _supabase
          .from('students')
          .select(
              'id, first_names, last_names, docs_verified, photo_url, child_dni_url, parent_dni_url, created_at')
          .eq('docs_verified', false)
          .order('created_at', ascending: false)
          .limit(10),
    ]);

    final paymentsInReview = List<Map<String, dynamic>>.from(results[0] ?? []);
    final upcomingEvents = List<Map<String, dynamic>>.from(results[1] ?? []);
    final unverifiedStudents = List<Map<String, dynamic>>.from(results[2] ?? []);

    // 1. Pagos y Vouchers por validar
    for (final p in paymentsInReview) {
      final pId = p['id'].toString();
      final st = p['students'];
      final stName = st != null
          ? '${st['first_names'] ?? ''} ${st['last_names'] ?? ''}'.trim()
          : 'Alumno';
      final dt = p['created_at'] != null
          ? DateTime.parse(p['created_at'].toString()).toLocal()
          : DateTime.now();
      items.add(
        RecreaNotificationItem(
          id: 'adm_pay_$pId',
          title: 'Voucher por Validar: S/ ${p['amount']}',
          subtitle: '$stName • ${p['concept']} (${p['payment_method'] ?? 'Transferencia'})',
          category: 'pago',
          route: '/payments',
          timestamp: dt,
          isUrgent: true,
        ),
      );
    }

    // 2. Alumnos con documentos recién subidos pendientes de validar
    for (final s in unverifiedStudents) {
      final hasFiles = (s['photo_url']?.toString().isNotEmpty ?? false) ||
          (s['child_dni_url']?.toString().isNotEmpty ?? false) ||
          (s['parent_dni_url']?.toString().isNotEmpty ?? false);
      if (hasFiles) {
        final sId = s['id'].toString();
        final stName = '${s['first_names'] ?? ''} ${s['last_names'] ?? ''}'.trim();
        final dt = s['created_at'] != null
            ? DateTime.parse(s['created_at'].toString()).toLocal()
            : DateTime.now();
        items.add(
          RecreaNotificationItem(
            id: 'adm_doc_$sId',
            title: 'Documentos por Verificar: $stName',
            subtitle: 'El apoderado subió archivos de matrícula para revisión.',
            category: 'matricula',
            route: '/enrollment',
            timestamp: dt,
          ),
        );
      }
    }

    // 3. Eventos Próximos del Calendario
    for (final ev in upcomingEvents) {
      final evId = ev['id'].toString();
      final evDate = DateTime.parse(ev['event_date'].toString());
      final dateFormatted = DateFormat('dd/MM/yyyy').format(evDate);
      items.add(
        RecreaNotificationItem(
          id: 'adm_ev_$evId',
          title: 'Evento ($dateFormatted): ${ev['title']}',
          subtitle: ev['description']?.toString().isNotEmpty == true
              ? ev['description'].toString()
              : 'Actividad programada en el calendario escolar',
          category: 'evento',
          route: '/calendar',
          timestamp: evDate,
        ),
      );
    }
  }

  Future<void> _loadMaestraNotifications(
    String userId,
    String todayStr,
    List<RecreaNotificationItem> items,
  ) async {
    final startOfDay =
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)
            .toUtc()
            .toIso8601String();

    final results = await Future.wait<dynamic>([
      _supabase.from('classrooms').select('id, name').eq('teacher_id', userId),
      _supabase
          .from('agenda_entries')
          .select('*')
          .eq('type', 'retraso')
          .eq('is_signed', false)
          .gte('created_at', startOfDay)
          .order('created_at', ascending: false),
      _supabase
          .from('calendar_events')
          .select('*')
          .gte('event_date', todayStr)
          .order('event_date', ascending: true)
          .limit(6),
      _supabase
          .from('agenda_entries')
          .select('*')
          .eq('type', 'comunicado')
          .order('created_at', ascending: false)
          .limit(6),
    ]);

    final myRooms = List<Map<String, dynamic>>.from(results[0] ?? []);
    final lateNotices = List<Map<String, dynamic>>.from(results[1] ?? []);
    final events = List<Map<String, dynamic>>.from(results[2] ?? []);
    final comunicados = List<Map<String, dynamic>>.from(results[3] ?? []);

    final myRoomNames =
        myRooms.map((r) => r['name'].toString().toLowerCase()).toList();

    for (final l in lateNotices) {
      final titleStr = (l['title']?.toString() ?? '').toLowerCase();
      final matchesRoom = myRoomNames.isEmpty ||
          myRoomNames.any((rName) => titleStr.contains(rName));
      if (matchesRoom) {
        final lId = l['id'].toString();
        final dt = l['created_at'] != null
            ? DateTime.parse(l['created_at'].toString()).toLocal()
            : DateTime.now();
        items.add(
          RecreaNotificationItem(
            id: 'mae_late_$lId',
            title: 'Aviso de Retraso: ${l['title']}',
            subtitle: '${l['content']} • Apoderado: ${l['author']}',
            category: 'retraso',
            route: '/home',
            timestamp: dt,
            isUrgent: true,
          ),
        );
      }
    }

    for (final c in comunicados) {
      final cId = c['id'].toString();
      final dt = c['created_at'] != null
          ? DateTime.parse(c['created_at'].toString()).toLocal()
          : DateTime.now();
      items.add(
        RecreaNotificationItem(
          id: 'mae_com_$cId',
          title: 'Comunicado: ${c['title']}',
          subtitle:
              (c['content']?.toString() ?? '').replaceAll(RegExp(r'\[IMG:.*?\]'), '').replaceAll(RegExp(r'\[REM:.*?\]'), '').trim(),
          category: 'comunicado',
          route: '/agenda?entryId=$cId',
          timestamp: dt,
        ),
      );
    }

    for (final ev in events) {
      final aud = (ev['target_audience']?.toString() ?? 'todos').toLowerCase();
      if (aud == 'todos' ||
          aud == 'maestras' ||
          ev['user_id']?.toString() == userId) {
        final evId = ev['id'].toString();
        final evDate = DateTime.parse(ev['event_date'].toString());
        final dateFormatted = DateFormat('dd/MM/yyyy').format(evDate);
        items.add(
          RecreaNotificationItem(
            id: 'mae_ev_$evId',
            title: 'Evento ($dateFormatted): ${ev['title']}',
            subtitle: ev['description']?.toString() ?? 'Ver en calendario',
            category: 'evento',
            route: '/calendar',
            timestamp: evDate,
          ),
        );
      }
    }
  }

  void _showLiveNotificationBanner(RecreaNotificationItem item) {
    if (!mounted) return;
    _removeActiveToast();

    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    _activeToastEntry = OverlayEntry(
      builder: (ctx) => Positioned(
        bottom: 92,
        left: 16,
        right: 16,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  _removeActiveToast();
                  if (mounted) {
                    setState(() => _markAsRead(item.id));
                    context.go(item.route);
                  }
                },
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: RecreaTheme.oscuro,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: item.color.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(item.icon, color: item.color, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 13,
                                color: RecreaTheme.blanco,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.subtitle,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Colors.white70,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'VER',
                        style: TextStyle(
                          color: RecreaTheme.turquesa,
                          fontWeight: FontWeight.w900,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(_activeToastEntry!);

    // Se destruye del DOM en exactamente 3 segundos sin depender de ScaffoldMessenger
    _activeToastTimer = Timer(const Duration(seconds: 3), () {
      _removeActiveToast();
    });
  }

  void _openNotificationsPanel() {
    _fetchNotifications();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: RecreaTheme.blanco,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final unread = _notifications
              .where((n) => !_readNotificationIds.contains(n.id))
              .length;
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.68,
            minChildSize: 0.45,
            maxChildSize: 0.92,
            builder: (ctx, scrollCtrl) => Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: RecreaTheme.bordeClaro,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                // HEADER RESPONSIVO SIN OVERFLOW EN PANTALLAS ANGOSTAS
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 14, 12),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: RecreaTheme.turquesaSuave,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.notifications_active_rounded,
                          color: RecreaTheme.turquesa,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Centro de Notificaciones',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w900,
                                color: RecreaTheme.oscuro,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              unread == 0
                                  ? 'Todo al día'
                                  : '$unread notificaciones nuevas',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: RecreaTheme.textoMudo,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (unread > 0) ...[
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: () {
                            setState(() {
                              _markAllCurrentAsRead();
                            });
                            setSheetState(() {});
                          },
                          style: TextButton.styleFrom(
                            backgroundColor: RecreaTheme.fondoBase,
                            foregroundColor: RecreaTheme.turquesa,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: const Icon(Icons.done_all_rounded, size: 15),
                          label: const Text(
                            'Leídas',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Divider(color: RecreaTheme.bordeClaro, height: 1),
                Expanded(
                  child: _notifications.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(32.0),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.notifications_off_rounded,
                                  size: 56,
                                  color: RecreaTheme.bordeClaro,
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'No tienes notificaciones pendientes',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                    color: RecreaTheme.oscuro,
                                  ),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'Aquí aparecerán comunicados, pagos, eventos y alertas en tiempo real.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: RecreaTheme.textoMudo,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.all(16),
                          itemCount: _notifications.length,
                          itemBuilder: (_, i) {
                            final item = _notifications[i];
                            final isRead =
                                _readNotificationIds.contains(item.id);
                            final dateLabel =
                                DateFormat('dd/MM • HH:mm').format(item.timestamp);

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(18),
                                onTap: () {
                                  setState(() => _markAsRead(item.id));
                                  Navigator.pop(ctx);
                                  context.go(item.route);
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: isRead
                                        ? RecreaTheme.fondoBase
                                        : item.color.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: isRead
                                          ? RecreaTheme.bordeClaro
                                          : item.color.withValues(alpha: 0.35),
                                      width: isRead ? 1 : 1.4,
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: item.color
                                              .withValues(alpha: 0.16),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                        ),
                                        child: Icon(
                                          item.icon,
                                          color: item.color,
                                          size: 20,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    item.title,
                                                    style: TextStyle(
                                                      fontWeight: isRead
                                                          ? FontWeight.w700
                                                          : FontWeight.w900,
                                                      fontSize: 13.5,
                                                      color: RecreaTheme.oscuro,
                                                    ),
                                                  ),
                                                ),
                                                if (!isRead)
                                                  Container(
                                                    width: 8,
                                                    height: 8,
                                                    decoration: BoxDecoration(
                                                      color: item.color,
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              item.subtitle,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: RecreaTheme.textoMudo,
                                                fontWeight: FontWeight.w600,
                                                height: 1.3,
                                              ),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              dateLabel,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w800,
                                                color: item.color,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        color: RecreaTheme.textoMudo,
                                        size: 18,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unread = _unreadCount;

    return InkWell(
      onTap: _openNotificationsPanel,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: unread > 0 ? RecreaTheme.rosaSuave : RecreaTheme.blanco,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: unread > 0
                ? RecreaTheme.rosa.withValues(alpha: 0.4)
                : RecreaTheme.bordeClaro,
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(
              unread > 0
                  ? Icons.notifications_active_rounded
                  : Icons.notifications_none_rounded,
              color: unread > 0 ? RecreaTheme.rosa : RecreaTheme.oscuro,
              size: 21,
            ),
            if (unread > 0)
              Positioned(
                right: -6,
                top: -6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: RecreaTheme.rosa,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: RecreaTheme.blanco, width: 1.5),
                  ),
                  child: Text(
                    unread > 9 ? '9+' : '$unread',
                    style: const TextStyle(
                      color: RecreaTheme.blanco,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
