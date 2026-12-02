import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:recrea_app/core/network/cloudinary_service.dart';
import 'package:recrea_app/core/widgets/auto_collapse_fab.dart';
import 'package:recrea_app/core/widgets/media_preview_dialog.dart';
import 'package:recrea_app/core/widgets/searchable_picker_field.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_theme.dart';
import '../../core/utils/error_translator.dart';

class AgendaScreen extends StatefulWidget {
  final String? focusEntryId;
  const AgendaScreen({super.key, this.focusEntryId});

  @override
  State<AgendaScreen> createState() => _AgendaScreenState();
}

class _AgendaScreenState extends State<AgendaScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  String _role = 'padre';
  String _filterType = 'todos'; // 'todos', 'anotacion', 'comunicado'

  static final Set<String> _signedIdsCache = {};
  Map<String, Set<String>> _signaturesByEntry = {}; // entry_id -> Set<parent_id>
  List<Map<String, dynamic>> _allParents = [];

  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _students = [];
  RealtimeChannel? _agendaRealtimeChannel;

  final Map<String, GlobalKey> _entryCardKeys = {};
  String? _highlightedEntryId;
  Timer? _highlightTimer;

  static const String _imgTagPrefix = '[IMG:';
  static const String _imgTagSuffix = ']';
  static const String _remTagPrefix = '[REM:';
  static const String _remTagSuffix = ']';

  @override
  void initState() {
    super.initState();
    _highlightedEntryId = widget.focusEntryId;
    _loadAgendaData();
    _setupAgendaRealtime();
  }

  @override
  void didUpdateWidget(covariant AgendaScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusEntryId != null &&
        widget.focusEntryId!.isNotEmpty &&
        widget.focusEntryId != oldWidget.focusEntryId) {
      _activateEntryFocus(widget.focusEntryId!);
    } else if (widget.focusEntryId != null && widget.focusEntryId!.isNotEmpty) {
      _activateEntryFocus(widget.focusEntryId!);
    }
  }

  void _activateEntryFocus(String entryId) {
    _highlightTimer?.cancel();
    setState(() {
      _filterType = 'todos';
      _highlightedEntryId = entryId;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToFocusedEntry(entryId);
    });
    _highlightTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && _highlightedEntryId == entryId) {
        setState(() => _highlightedEntryId = null);
      }
    });
  }

  void _scrollToFocusedEntry(String entryId) {
    final key = _entryCardKeys[entryId];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        alignment: 0.12,
      );
    }
  }

  void _setupAgendaRealtime() {
    try {
      _agendaRealtimeChannel = _supabase
          .channel('agenda_live_sync_${DateTime.now().millisecondsSinceEpoch}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'agenda_entries',
            callback: (_) {
              if (mounted) _loadAgendaData();
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'agenda_signatures',
            callback: (_) {
              if (mounted) _loadAgendaData();
            },
          )
          .subscribe();
    } catch (_) {}
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    if (_agendaRealtimeChannel != null) {
      _supabase.removeChannel(_agendaRealtimeChannel!);
    }
    super.dispose();
  }

  String? _extractImageUrl(Map<String, dynamic> item) {
    final direct = item['image_url']?.toString();
    if (direct != null && direct.isNotEmpty) return direct;

    final rawContent = item['content']?.toString() ?? '';
    final idx = rawContent.indexOf(_imgTagPrefix);
    if (idx != -1) {
      final endIdx = rawContent.indexOf(_imgTagSuffix, idx);
      if (endIdx != -1) {
        return rawContent.substring(idx + _imgTagPrefix.length, endIdx).trim();
      }
    }
    return null;
  }

  String _cleanContentText(Map<String, dynamic> item) {
    String rawContent = item['content']?.toString() ?? '';
    rawContent = rawContent.replaceAll(RegExp(r'\[IMG:.*?\]'), '');
    rawContent = rawContent.replaceAll(RegExp(r'\[REM:.*?\]'), '');
    return rawContent.trim();
  }

  String _appendReminderPing(String rawContent, String targetIdsCsv) {
    final cleaned = rawContent.replaceAll(RegExp(r'\[REM:.*?\]'), '').trimRight();
    final ts = DateTime.now().millisecondsSinceEpoch;
    return '$cleaned\n$_remTagPrefix$ts:$targetIdsCsv$_remTagSuffix';
  }

  Future<void> _sendReminderToParent(
    Map<String, dynamic> entry,
    Map<String, dynamic> parent, {
    bool openWhatsApp = false,
    bool showFeedback = true,
  }) async {
    bool dbSaved = false;
    final parentId = parent['id']?.toString() ?? 'ALL';

    // 1. Intentamos en agenda_reminders si tiene permisos
    try {
      await _supabase.from('agenda_reminders').insert({
        'entry_id': entry['id'],
        'parent_id': parent['id'],
      });
      dbSaved = true;
    } catch (_) {}

    // 2. Actualizamos el propio comunicado en agenda_entries (dispara Realtime UPDATE al 100% sin violar CHECK de type)
    try {
      final newContent = _appendReminderPing(
        entry['content']?.toString() ?? '',
        parentId,
      );
      await _supabase
          .from('agenda_entries')
          .update({
            'show_in_carousel': true,
            'content': newContent,
          })
          .eq('id', entry['id']);
      entry['content'] = newContent;
      entry['show_in_carousel'] = true;
      dbSaved = true;
    } catch (e) {
      if (!dbSaved && !openWhatsApp && showFeedback && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo enviar el recordatorio. Inténtalo nuevamente.')),
            backgroundColor: RecreaTheme.rosa,
            duration: const Duration(seconds: 3),
          ),
        );
        return;
      }
    }

    if (openWhatsApp && (parent['phone']?.toString().isNotEmpty ?? false)) {
      final cleanPhone =
          parent['phone'].toString().replaceAll(RegExp(r'[^0-9]'), '');
      final fullPhone =
          cleanPhone.startsWith('51') ? cleanPhone : '51$cleanPhone';
      final msg = Uri.encodeComponent(
        'Hola ${parent['full_name']}, le recordamos firmar el comunicado "${entry['title']}" en la app RECREA.',
      );
      final uri = Uri.parse('https://wa.me/$fullPhone?text=$msg');
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }

    if (showFeedback && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            openWhatsApp
                ? 'Recordatorio enviado y WhatsApp abierto para ${parent['full_name']}'
                : '¡Notificación de recordatorio enviada a ${parent['full_name']}!',
          ),
          backgroundColor: RecreaTheme.verde,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _notifyAllPendingParents(
    Map<String, dynamic> entry,
    List<Map<String, dynamic>> pendingParents,
  ) async {
    if (pendingParents.isEmpty) return;
    bool sentOk = false;

    try {
      final rows = pendingParents
          .map((p) => {
                'entry_id': entry['id'],
                'parent_id': p['id'],
              })
          .toList();
      await _supabase.from('agenda_reminders').insert(rows);
      sentOk = true;
    } catch (_) {}

    try {
      final parentIdsCsv =
          pendingParents.map((p) => p['id'].toString()).join(',');
      final newContent = _appendReminderPing(
        entry['content']?.toString() ?? '',
        parentIdsCsv.isEmpty ? 'ALL' : parentIdsCsv,
      );
      await _supabase
          .from('agenda_entries')
          .update({
            'show_in_carousel': true,
            'content': newContent,
          })
          .eq('id', entry['id']);
      entry['content'] = newContent;
      entry['show_in_carousel'] = true;
      sentOk = true;
    } catch (e) {
      if (!sentOk && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo enviar la notificación. Inténtalo nuevamente.')),
            backgroundColor: RecreaTheme.rosa,
            duration: const Duration(seconds: 3),
          ),
        );
        return;
      }
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '¡Recordatorio enviado en tiempo real a ${pendingParents.length} padres pendientes!',
          ),
          backgroundColor: RecreaTheme.verde,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  void _showSignaturesModal(Map<String, dynamic> entry) {
    final String entryId = entry['id'].toString();
    final Set<String> signedIds = _signaturesByEntry[entryId] ?? {};

    final signedParents =
        _allParents.where((p) => signedIds.contains(p['id'])).toList();
    final pendingParents =
        _allParents.where((p) => !signedIds.contains(p['id'])).toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: RecreaTheme.blanco,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        builder: (ctx, scrollCtrl) => DefaultTabController(
          length: 2,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: RecreaTheme.bordeClaro,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry['title']?.toString() ?? 'Comunicado',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: RecreaTheme.oscuro,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (pendingParents.isNotEmpty)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          backgroundColor: RecreaTheme.rosaSuave,
                          foregroundColor: RecreaTheme.rosa,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(
                          Icons.notifications_active_rounded,
                          size: 16,
                        ),
                        label: const Text(
                          'Notificar a todos',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () async {
                          await _notifyAllPendingParents(entry, pendingParents);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                  ],
                ),
              ),
              TabBar(
                indicatorColor: RecreaTheme.turquesa,
                labelColor: RecreaTheme.turquesa,
                unselectedLabelColor: RecreaTheme.textoMudo,
                labelStyle: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
                tabs: [
                  Tab(text: 'Pendientes (${pendingParents.length})'),
                  Tab(text: 'Firmaron (${signedParents.length})'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    pendingParents.isEmpty
                        ? const Center(
                            child: Text(
                              'Todos los padres han firmado.',
                              style: TextStyle(color: RecreaTheme.textoMudo),
                            ),
                          )
                        : ListView.builder(
                            controller: scrollCtrl,
                            padding: const EdgeInsets.all(16),
                            itemCount: pendingParents.length,
                            itemBuilder: (_, i) {
                              final p = pendingParents[i];
                              final hasPhone =
                                  (p['phone']?.toString().isNotEmpty ?? false);
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: RecreaTheme.fondoBase,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.pending_actions_rounded,
                                      color: RecreaTheme.amarillo,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            p['full_name'],
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 13.5,
                                              color: RecreaTheme.oscuro,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if ((p['child_name'] as String)
                                              .isNotEmpty)
                                            Text(
                                              'Alumno: ${p['child_name']}',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: RecreaTheme.textoMudo,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    // Botón para notificar dentro de la app
                                    TextButton.icon(
                                      onPressed: () => _sendReminderToParent(
                                        entry,
                                        p,
                                        openWhatsApp: false,
                                      ),
                                      style: TextButton.styleFrom(
                                        backgroundColor:
                                            RecreaTheme.rosaSuave,
                                        foregroundColor: RecreaTheme.rosa,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.notifications_active_rounded,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        'App',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    if (hasPhone) ...[
                                      const SizedBox(width: 6),
                                      IconButton(
                                        tooltip: 'Recordar por WhatsApp',
                                        style: IconButton.styleFrom(
                                          backgroundColor:
                                              RecreaTheme.turquesaSuave,
                                          foregroundColor: RecreaTheme.turquesa,
                                          padding: const EdgeInsets.all(7),
                                          minimumSize: Size.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                        ),
                                        onPressed: () => _sendReminderToParent(
                                          entry,
                                          p,
                                          openWhatsApp: true,
                                        ),
                                        icon: const Icon(
                                          Icons.chat_rounded,
                                          size: 15,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                    signedParents.isEmpty
                        ? const Center(
                            child: Text(
                              'Aún nadie ha firmado.',
                              style: TextStyle(color: RecreaTheme.textoMudo),
                            ),
                          )
                        : ListView.builder(
                            controller: scrollCtrl,
                            padding: const EdgeInsets.all(16),
                            itemCount: signedParents.length,
                            itemBuilder: (_, i) {
                              final p = signedParents[i];
                              return ListTile(
                                leading: const Icon(
                                  Icons.check_circle_rounded,
                                  color: RecreaTheme.verde,
                                ),
                                title: Text(
                                  p['full_name'],
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                                subtitle: (p['child_name'] as String).isNotEmpty
                                    ? Text(
                                        'Alumno: ${p['child_name']}',
                                        style: const TextStyle(fontSize: 11.5),
                                      )
                                    : null,
                              );
                            },
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _loadAgendaData() async {
    if (_items.isEmpty) setState(() => _isLoading = true);
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) return;

      final results = await Future.wait<dynamic>([
        _supabase
            .from('profiles')
            .select('role, full_name')
            .eq('id', user.id)
            .maybeSingle(),
        _supabase
            .from('agenda_entries')
            .select('*')
            .order('created_at', ascending: false),
        _supabase
            .from('students')
            .select('id, first_names, last_names, classroom_id, classrooms(name)')
            .order('first_names'),
        _supabase
            .from('student_parents')
            .select('student_id')
            .eq('parent_id', user.id),
        _supabase.from('classrooms').select('id, name').eq('teacher_id', user.id),
      ]);

      final profile = results[0] as Map<String, dynamic>?;
      final dbList = List<Map<String, dynamic>>.from(results[1] ?? []);
      final stList = List<Map<String, dynamic>>.from(results[2] ?? []);
      final relList = List<Map<String, dynamic>>.from(results[3] ?? []);
      final teacherRooms = List<Map<String, dynamic>>.from(results[4] ?? []);

      _role = (profile?['role']?.toString() ?? 'padre').trim().toLowerCase();

      final Set<String> myChildIds =
          relList.map((r) => r['student_id'].toString()).toSet();

      if (_role == 'maestra' && teacherRooms.isNotEmpty) {
        final roomIds = teacherRooms.map((r) => r['id']).toSet();
        final filteredSt =
            stList.where((s) => roomIds.contains(s['classroom_id'])).toList();
        _students = filteredSt.isNotEmpty ? filteredSt : stList;
      } else if (_role != 'padre') {
        _students = stList;
      }

      try {
        final sigRes =
            await _supabase.from('agenda_signatures').select('entry_id, parent_id');
        final Map<String, Set<String>> sigMap = {};
        for (var row in sigRes) {
          final eId = row['entry_id'].toString();
          sigMap.putIfAbsent(eId, () => {});
          sigMap[eId]!.add(row['parent_id'].toString());
        }
        _signaturesByEntry = sigMap;
      } catch (_) {}

      if (_role != 'padre') {
        try {
          final pRes = await _supabase
              .from('student_parents')
              .select('parent_id, profiles(id, full_name, phone), students(first_names, last_names)');
          final Map<String, Map<String, dynamic>> uniqueParents = {};
          for (var row in pRes) {
            final p = row['profiles'];
            final st = row['students'];
            final pid = (p?['id'] ?? row['parent_id'])?.toString();
            if (pid != null && pid.isNotEmpty) {
              final childName = st != null
                  ? '${st['first_names'] ?? ''} ${st['last_names'] ?? ''}'.trim()
                  : '';
              uniqueParents[pid] = {
                'id': pid,
                'full_name': p?['full_name']?.toString() ?? 'Apoderado',
                'phone': p?['phone']?.toString() ?? '',
                'child_name': childName,
              };
            }
          }
          _allParents = uniqueParents.values.toList();
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          if (dbList.isNotEmpty) {
            final now = DateTime.now();
            final filteredList = dbList.where((e) {
              final type = e['type']?.toString();
              final entryStudentId = e['student_id']?.toString() ?? '';

              if (type == 'retraso' || type == 'recordatorio') return false;

              // Regla de auto-ocultar a las 24 horas para "Anotación del Niño" que ya fue firmada
              if (type == 'anotacion' && e['is_signed'] == true) {
                final refDateStr =
                    e['signed_at']?.toString() ?? e['created_at']?.toString();
                if (refDateStr != null && refDateStr.isNotEmpty) {
                  try {
                    final refDate = DateTime.parse(refDateStr).toLocal();
                    if (now.difference(refDate) >= const Duration(hours: 24)) {
                      return false;
                    }
                  } catch (_) {}
                } else {
                  return false;
                }
              }

              if (_role == 'padre') {
                if (type == 'anotacion' &&
                    entryStudentId.isNotEmpty &&
                    myChildIds.isNotEmpty &&
                    !myChildIds.contains(entryStudentId)) {
                  return false;
                }
              }

              return true;
            }).toList();

            _items = filteredList.map((e) {
              final item = Map<String, dynamic>.from(e);
              final id = item['id'].toString();

              if (_role == 'padre' && item['type'] == 'comunicado') {
                item['is_signed'] =
                    _signaturesByEntry[id]?.contains(user.id) ?? false;
              }

              if (_signedIdsCache.contains(id)) {
                item['is_signed'] = true;
              }
              return item;
            }).toList();
          } else {
            _items = [];
          }
        });
        if (_highlightedEntryId != null && _highlightedEntryId!.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _scrollToFocusedEntry(_highlightedEntryId!);
          });
        }
      }
    } catch (_) {
      if (mounted) setState(() => _items = []);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _signEntry(int index) async {
    final item = _items[index];
    if (item['is_signed'] == true) return;

    final String itemId = item['id'].toString();
    final String nowIso = DateTime.now().toIso8601String();
    final user = _supabase.auth.currentUser;

    setState(() {
      _items[index]['is_signed'] = true;
      _items[index]['signed_at'] = nowIso;
      _signedIdsCache.add(itemId);
    });

    try {
      if (item['type'] == 'comunicado' && user != null) {
        await _supabase.from('agenda_signatures').upsert(
          {
            'entry_id': item['id'],
            'parent_id': user.id,
            'signed_at': nowIso,
          },
          onConflict: 'entry_id,parent_id',
        );
        _signaturesByEntry.putIfAbsent(itemId, () => {}).add(user.id);
      } else {
        await _supabase
            .from('agenda_entries')
            .update({'is_signed': true, 'signed_at': nowIso})
            .eq('id', item['id']);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Firma registrada y guardada correctamente.'),
            backgroundColor: RecreaTheme.verde,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo registrar tu firma. Inténtalo nuevamente.')),
            backgroundColor: RecreaTheme.rosa,
          ),
        );
      }
    }
  }

  Future<void> _toggleCarouselVisibility(int index) async {
    final item = _items[index];
    final String itemId = item['id'].toString();
    final bool currentVal = item['show_in_carousel'] != false;
    final bool newVal = !currentVal;

    setState(() {
      _items[index]['show_in_carousel'] = newVal;
    });

    try {
      await _supabase
          .from('agenda_entries')
          .update({'show_in_carousel': newVal})
          .eq('id', itemId);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              newVal
                  ? 'Comunicado visible en el carrusel de padres.'
                  : 'Comunicado retirado del carrusel (sigue en la Agenda).',
            ),
            backgroundColor: newVal ? RecreaTheme.turquesa : RecreaTheme.oscuro,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _items[index]['show_in_carousel'] = currentVal;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo actualizar el comunicado.')),
            backgroundColor: RecreaTheme.rosa,
          ),
        );
      }
    }
  }

  Future<void> _showEditEntryDialog(Map<String, dynamic> item, int index) async {
    final titleCtrl = TextEditingController(text: item['title']?.toString() ?? '');
    final contentCtrl = TextEditingController(text: _cleanContentText(item));
    final String? existingImg = _extractImageUrl(item);
    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text(
            'Editar Comunicado / Anotación',
            style: TextStyle(fontWeight: FontWeight.bold, color: RecreaTheme.oscuro, fontSize: 18),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Título / Asunto'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: contentCtrl,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Detalle del mensaje'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancelar', style: TextStyle(color: RecreaTheme.textoMudo)),
            ),
            ElevatedButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      if (titleCtrl.text.trim().isEmpty || contentCtrl.text.trim().isEmpty) {
                        return;
                      }
                      setDialogState(() => isSaving = true);
                      try {
                        String finalContent = contentCtrl.text.trim();
                        if (existingImg != null && existingImg.isNotEmpty) {
                          finalContent = '$finalContent\n$_imgTagPrefix$existingImg$_imgTagSuffix';
                        }
                        await _supabase
                            .from('agenda_entries')
                            .update({
                              'title': titleCtrl.text.trim(),
                              'content': finalContent,
                            })
                            .eq('id', item['id']);

                        if (mounted) {
                          setState(() {
                            _items[index]['title'] = titleCtrl.text.trim();
                            _items[index]['content'] = finalContent;
                          });
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Registro actualizado correctamente.'),
                              backgroundColor: RecreaTheme.verde,
                            ),
                          );
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo actualizar el registro.')),
                              backgroundColor: RecreaTheme.rosa,
                            ),
                          );
                        }
                      } finally {
                        if (ctx.mounted) setDialogState(() => isSaving = false);
                      }
                    },
              child: Text(isSaving ? 'Guardando...' : 'Guardar Cambios'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteEntry(Map<String, dynamic> item, int index) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RecreaTheme.blanco,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text(
          'Eliminar registro',
          style: TextStyle(fontWeight: FontWeight.w900, color: RecreaTheme.oscuro),
        ),
        content: Text(
          '¿Estás seguro(a) de eliminar "${item['title'] ?? 'este comunicado'}"? Esta acción no se puede deshacer.',
          style: const TextStyle(color: RecreaTheme.oscuro, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: RecreaTheme.textoMudo)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: RecreaTheme.rosa),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sí, eliminar'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final entryId = item['id'];
      // Eliminamos firmas y recordatorios asociados primero por seguridad
      try {
        await _supabase.from('agenda_signatures').delete().eq('entry_id', entryId);
      } catch (_) {}
      try {
        await _supabase.from('agenda_reminders').delete().eq('entry_id', entryId);
      } catch (_) {}

      await _supabase.from('agenda_entries').delete().eq('id', entryId);

      if (mounted) {
        setState(() {
          _items.removeAt(index);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Registro eliminado de la agenda.'),
            backgroundColor: RecreaTheme.oscuro,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo eliminar el registro.')),
            backgroundColor: RecreaTheme.rosa,
          ),
        );
      }
    }
  }

  Future<void> _showCreateEntryDialog() async {
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    String selectedType = _role == 'admin' ? 'comunicado' : 'anotacion';
    bool showInCarousel = true;
    String? selectedStudentId =
        _students.isNotEmpty ? _students.first['id'].toString() : null;
    String? attachedPhotoUrl;
    bool isUploadingPhoto = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'Enviar Comunicado / Anotación',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: RecreaTheme.oscuro,
              fontSize: 18,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: selectedType,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Tipo de registro',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'anotacion',
                        child: Text(
                          'Anotación del Niño (Conducta / Logro)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'comunicado',
                        child: Text(
                          'Comunicado General / Aula',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => selectedType = v ?? 'anotacion'),
                  ),
                  if (selectedType == 'anotacion' && _students.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SearchablePickerField(
                      label: 'Buscar Alumno(a) (Nombre o Aula)',
                      hintText: 'Escribe nombre o apellido...',
                      items: _students.map((s) {
                        final fullName =
                            '${s['first_names'] ?? ''} ${s['last_names'] ?? ''}'.trim();
                        final roomLabel = s['classrooms']?['name']?.toString() ?? '';
                        return SearchablePickerItem(
                          id: s['id'].toString(),
                          title: fullName,
                          subtitle: roomLabel.isNotEmpty ? 'Aula: $roomLabel' : null,
                          searchText: '$fullName $roomLabel',
                        );
                      }).toList(),
                      selectedId: selectedStudentId,
                      onSelected: (v) =>
                          setDialogState(() => selectedStudentId = v),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Título breve',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: contentCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Detalle del mensaje',
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          vertical: 14,
                          horizontal: 14,
                        ),
                        side: BorderSide(
                          color: attachedPhotoUrl != null
                              ? RecreaTheme.verde
                              : RecreaTheme.turquesa,
                          width: 1.4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: isUploadingPhoto
                          ? null
                          : () async {
                              setDialogState(() => isUploadingPhoto = true);
                              final url =
                                  await CloudinaryService.pickAndUploadImage();
                              setDialogState(() {
                                if (url != null) attachedPhotoUrl = url;
                                isUploadingPhoto = false;
                              });
                            },
                      icon: isUploadingPhoto
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: RecreaTheme.turquesa,
                              ),
                            )
                          : Icon(
                              attachedPhotoUrl != null
                                  ? Icons.check_circle_rounded
                                  : Icons.add_photo_alternate_rounded,
                              color: attachedPhotoUrl != null
                                  ? RecreaTheme.verde
                                  : RecreaTheme.turquesa,
                            ),
                      label: Text(
                        isUploadingPhoto
                            ? 'Subiendo foto...'
                            : (attachedPhotoUrl != null
                                ? 'Foto adjuntada (Cambiar)'
                                : 'Adjuntar Foto / Afiche (Opcional)'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                          color: attachedPhotoUrl != null
                              ? Colors.green[800]
                              : RecreaTheme.turquesa,
                        ),
                      ),
                    ),
                  ),
                  if (_role == 'admin' && selectedType == 'comunicado') ...[
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: RecreaTheme.turquesa,
                      title: const Text(
                        'Destacar en carrusel inicial',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: RecreaTheme.oscuro,
                        ),
                      ),
                      subtitle: const Text(
                        'Se mantendrá visible hasta que lo retires',
                        style: TextStyle(
                          fontSize: 11,
                          color: RecreaTheme.textoMudo,
                        ),
                      ),
                      value: showInCarousel,
                      onChanged: (v) =>
                          setDialogState(() => showInCarousel = v),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'Cancelar',
                style: TextStyle(color: RecreaTheme.textoMudo),
              ),
            ),
            ElevatedButton(
              onPressed: isUploadingPhoto
                  ? null
                  : () async {
                      if (titleCtrl.text.trim().isEmpty ||
                          contentCtrl.text.trim().isEmpty) {
                        return;
                      }

                      final String authorName = _role == 'admin'
                          ? 'Dirección RECREA'
                          : 'Docente de Aula';

                      final String finalContent = attachedPhotoUrl != null
                          ? '${contentCtrl.text.trim()}\n$_imgTagPrefix$attachedPhotoUrl$_imgTagSuffix'
                          : contentCtrl.text.trim();

                      try {
                        final inserted = await _supabase
                            .from('agenda_entries')
                            .insert({
                              'student_id': selectedType == 'anotacion'
                                  ? selectedStudentId
                                  : null,
                              'type': selectedType,
                              'title': titleCtrl.text.trim(),
                              'content': finalContent,
                              'author': authorName,
                              'is_signed': false,
                              'show_in_carousel': selectedType == 'comunicado' &&
                                      _role == 'admin'
                                  ? showInCarousel
                                  : false,
                            })
                            .select()
                            .maybeSingle();

                        if (inserted != null && mounted) {
                          setState(() {
                            _items.insert(0, Map<String, dynamic>.from(inserted));
                          });
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo publicar en la agenda. Inténtalo nuevamente.')),
                              backgroundColor: RecreaTheme.rosa,
                            ),
                          );
                        }
                      }

                      if (ctx.mounted) Navigator.pop(ctx);
                    },
              child: const Text('Enviar a Agenda'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalComunicados =
        _items.where((e) => e['type'] == 'comunicado').length;
    final totalAnotaciones =
        _items.where((e) => e['type'] == 'anotacion').length;

    // Para Admin/Maestra, un comunicado cuenta como firmado cuando al menos 1 o todos los padres firmaron
    int totalSigned = 0;
    for (final e in _items) {
      if (e['type'] == 'comunicado' && _role != 'padre') {
        final sigCount =
            (_signaturesByEntry[e['id'].toString()] ?? {}).length;
        if (_allParents.isNotEmpty && sigCount >= _allParents.length) {
          totalSigned++;
        } else if (_allParents.isEmpty && e['is_signed'] == true) {
          totalSigned++;
        }
      } else {
        if (e['is_signed'] == true) totalSigned++;
      }
    }
    final pendingSignatures = (_items.length - totalSigned).clamp(0, 999);

    final filteredList = _filterType == 'todos'
        ? _items
        : _items.where((e) => e['type'] == _filterType).toList();

    return Scaffold(
      backgroundColor: RecreaTheme.fondoBase,
      floatingActionButton: _role != 'padre'
          ? AutoCollapseFab(
              label: 'Nueva Nota',
              expandedIcon: Icons.edit_note_rounded,
              onPressed: _showCreateEntryDialog,
            )
          : null,
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: RecreaTheme.turquesa),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final isDesktop = constraints.maxWidth >= 900;
                final useTwoCols = constraints.maxWidth >= 1000;

                return RefreshIndicator(
                  color: RecreaTheme.turquesa,
                  onRefresh: _loadAgendaData,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.all(isDesktop ? 32 : 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isDesktop)
                          Row(
                            children: [
                              Expanded(
                                flex: 6,
                                child: _buildSummaryHeader(
                                  totalComunicados: totalComunicados,
                                  totalAnotaciones: totalAnotaciones,
                                  pendingSignatures: pendingSignatures,
                                ),
                              ),
                              const SizedBox(width: 20),
                              Expanded(
                                flex: 4,
                                child: _buildSegmentedFilterBar(
                                  totalAll: _items.length,
                                  totalAnotaciones: totalAnotaciones,
                                  totalComunicados: totalComunicados,
                                ),
                              ),
                            ],
                          )
                        else ...[
                          _buildSummaryHeader(
                            totalComunicados: totalComunicados,
                            totalAnotaciones: totalAnotaciones,
                            pendingSignatures: pendingSignatures,
                          ),
                          const SizedBox(height: 18),
                          _buildSegmentedFilterBar(
                            totalAll: _items.length,
                            totalAnotaciones: totalAnotaciones,
                            totalComunicados: totalComunicados,
                          ),
                        ],
                        const SizedBox(height: 20),
                        if (filteredList.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(32),
                            decoration: BoxDecoration(
                              color: RecreaTheme.blanco,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: const Column(
                              children: [
                                Icon(
                                  Icons.mark_email_read_rounded,
                                  size: 56,
                                  color: RecreaTheme.bordeClaro,
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'No hay registros en esta categoría.',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: RecreaTheme.textoMudo,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (useTwoCols)
                          _buildDesktopTwoColumnAgendaGrid(filteredList)
                        else
                          ...filteredList.map((item) {
                            final originalIndex = _items.indexOf(item);
                            return _buildAgendaCard(item, originalIndex);
                          }),
                        const SizedBox(height: 60),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildDesktopTwoColumnAgendaGrid(List<Map<String, dynamic>> list) {
    final List<Widget> leftCol = [];
    final List<Widget> rightCol = [];

    for (int i = 0; i < list.length; i++) {
      final item = list[i];
      final originalIndex = _items.indexOf(item);
      final card = _buildAgendaCard(item, originalIndex);
      if (i.isEven) {
        leftCol.add(card);
      } else {
        rightCol.add(card);
      }
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Column(children: leftCol)),
        const SizedBox(width: 20),
        Expanded(child: Column(children: rightCol)),
      ],
    );
  }

  Widget _buildSegmentedFilterBar({
    required int totalAll,
    required int totalAnotaciones,
    required int totalComunicados,
  }) {
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSegmentTab(
              label: 'Todos ($totalAll)',
              value: 'todos',
              activeColor: RecreaTheme.turquesa,
            ),
          ),
          Expanded(
            child: _buildSegmentTab(
              label: 'Aula ($totalAnotaciones)',
              value: 'anotacion',
              activeColor: RecreaTheme.turquesa,
            ),
          ),
          Expanded(
            child: _buildSegmentTab(
              label: 'Avisos ($totalComunicados)',
              value: 'comunicado',
              activeColor: RecreaTheme.rosa,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentTab({
    required String label,
    required String value,
    required Color activeColor,
  }) {
    final isSelected = _filterType == value;
    return InkWell(
      onTap: () => setState(() => _filterType = value),
      borderRadius: BorderRadius.circular(15),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: isSelected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: isSelected ? RecreaTheme.blanco : RecreaTheme.textoMudo,
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryHeader({
    required int totalComunicados,
    required int totalAnotaciones,
    required int pendingSignatures,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: RecreaTheme.oscuro.withValues(alpha: 0.04),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildCounterBadge(
              label: 'Anotaciones',
              count: totalAnotaciones.toString(),
              icon: Icons.favorite_border_rounded,
              color: RecreaTheme.turquesa,
              bgColor: RecreaTheme.turquesaSuave,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildCounterBadge(
              label: 'Comunicados',
              count: totalComunicados.toString(),
              icon: Icons.notifications_none_rounded,
              color: RecreaTheme.rosa,
              bgColor: RecreaTheme.rosaSuave,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildCounterBadge(
              label: pendingSignatures == 0 ? 'Todo firmado' : 'Por firmar',
              count: pendingSignatures.toString(),
              icon: pendingSignatures == 0
                  ? Icons.verified_rounded
                  : Icons.draw_rounded,
              color: pendingSignatures == 0
                  ? RecreaTheme.verde
                  : RecreaTheme.amarillo,
              bgColor: pendingSignatures == 0
                  ? RecreaTheme.verdeSuave
                  : RecreaTheme.amarilloSuave,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCounterBadge({
    required String label,
    required String count,
    required IconData icon,
    required Color color,
    required Color bgColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: RecreaTheme.fondoBase,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: bgColor, shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(height: 8),
          Text(
            count,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: RecreaTheme.oscuro,
            ),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: RecreaTheme.textoMudo,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildAgendaCard(Map<String, dynamic> item, int index) {
    final String itemId = item['id'].toString();
    final GlobalKey cardKey = _entryCardKeys.putIfAbsent(itemId, () => GlobalKey());
    final bool isHighlighted = _highlightedEntryId == itemId;
    final bool isAnotacion = item['type'] == 'anotacion';
    final bool isSigned = item['is_signed'] == true;
    final Color accentColor =
        isAnotacion ? RecreaTheme.turquesa : RecreaTheme.rosa;
    final Color softColor =
        isAnotacion ? RecreaTheme.turquesaSuave : RecreaTheme.rosaSuave;

    final String dateFormatted = item['created_at'] != null
        ? DateFormat('dd/MM/yyyy • HH:mm')
            .format(DateTime.parse(item['created_at'].toString()).toLocal())
        : '';

    final String? attachedImageUrl = _extractImageUrl(item);
    final String cleanContent = _cleanContentText(item);

    final int signedParentsCount =
        (_signaturesByEntry[itemId] ?? {}).length;

    return AnimatedContainer(
      key: cardKey,
      duration: const Duration(milliseconds: 350),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isHighlighted
            ? accentColor.withValues(alpha: 0.08)
            : RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: isHighlighted
              ? accentColor
              : isSigned
                  ? RecreaTheme.bordeClaro
                  : accentColor.withValues(alpha: 0.35),
          width: isHighlighted ? 2.5 : 1.3,
        ),
        boxShadow: [
          BoxShadow(
            color: isHighlighted
                ? accentColor.withValues(alpha: 0.18)
                : RecreaTheme.oscuro.withValues(alpha: 0.03),
            blurRadius: isHighlighted ? 28 : 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isHighlighted) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: accentColor,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.notifications_active_rounded, size: 13, color: RecreaTheme.blanco),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Seleccionado desde tu notificación',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: RecreaTheme.blanco,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: softColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isAnotacion
                          ? Icons.child_care_rounded
                          : Icons.campaign_rounded,
                      size: 14,
                      color: accentColor,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isAnotacion ? 'Anotación del Niño' : 'Comunicado Oficial',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: accentColor,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    dateFormatted,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: RecreaTheme.textoMudo,
                    ),
                  ),
                  if (_role != 'padre') ...[
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => _showEditEntryDialog(item, index),
                      borderRadius: BorderRadius.circular(8),
                      child: const Padding(
                        padding: EdgeInsets.all(4.0),
                        child: Icon(
                          Icons.edit_outlined,
                          size: 16,
                          color: RecreaTheme.turquesa,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => _confirmDeleteEntry(item, index),
                      borderRadius: BorderRadius.circular(8),
                      child: const Padding(
                        padding: EdgeInsets.all(4.0),
                        child: Icon(
                          Icons.delete_outline_rounded,
                          size: 16,
                          color: RecreaTheme.rosa,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            item['title']?.toString() ?? '',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: RecreaTheme.oscuro,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            cleanContent,
            style: const TextStyle(
              fontSize: 14,
              color: RecreaTheme.oscuro,
              height: 1.4,
            ),
          ),
          if (attachedImageUrl != null && attachedImageUrl.isNotEmpty) ...[
            const SizedBox(height: 14),
            InkWell(
              onTap: () => MediaPreviewDialog.show(
                context,
                title: item['title']?.toString() ?? 'Imagen adjunta',
                url: attachedImageUrl,
              ),
              borderRadius: BorderRadius.circular(18),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    Image.network(
                      attachedImageUrl,
                      height: 185,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                    Container(
                      margin: const EdgeInsets.all(10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: RecreaTheme.oscuro.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.zoom_in_rounded,
                            color: RecreaTheme.blanco,
                            size: 15,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Ver imagen completa',
                            style: TextStyle(
                              color: RecreaTheme.blanco,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          const Divider(color: RecreaTheme.bordeClaro, height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Icon(
                      Icons.person_outline_rounded,
                      size: 16,
                      color: RecreaTheme.textoMudo,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        item['author']?.toString() ?? 'Docente',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: RecreaTheme.textoMudo,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (_role != 'padre' && !isAnotacion)
                InkWell(
                  onTap: () => _showSignaturesModal(item),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: signedParentsCount > 0 &&
                              signedParentsCount >= _allParents.length &&
                              _allParents.isNotEmpty
                          ? RecreaTheme.verdeSuave
                          : RecreaTheme.turquesaSuave,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: signedParentsCount > 0 &&
                                signedParentsCount >= _allParents.length &&
                                _allParents.isNotEmpty
                            ? RecreaTheme.verde
                            : RecreaTheme.turquesa,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.fact_check_rounded,
                          size: 15,
                          color: signedParentsCount > 0 &&
                                  signedParentsCount >= _allParents.length &&
                                  _allParents.isNotEmpty
                              ? Colors.green[800]
                              : RecreaTheme.turquesa,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Firmas ($signedParentsCount/${_allParents.length})',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: signedParentsCount > 0 &&
                                    signedParentsCount >= _allParents.length &&
                                    _allParents.isNotEmpty
                                ? Colors.green[800]
                                : RecreaTheme.turquesa,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                InkWell(
                  onTap: (_role == 'padre' && !isSigned)
                      ? () => _signEntry(index)
                      : null,
                  borderRadius: BorderRadius.circular(14),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: isSigned
                          ? RecreaTheme.verdeSuave
                          : RecreaTheme.amarilloSuave,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color:
                            isSigned ? RecreaTheme.verde : RecreaTheme.amarillo,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isSigned
                              ? Icons.check_circle_rounded
                              : (_role == 'padre'
                                  ? Icons.draw_rounded
                                  : Icons.hourglass_bottom_rounded),
                          size: 15,
                          color: isSigned
                              ? RecreaTheme.verde
                              : Colors.orange[900],
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isSigned
                              ? 'Firmado (Visto)'
                              : (_role == 'padre'
                                  ? 'Firmar de enterado'
                                  : 'Pendiente'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: isSigned
                                ? Colors.green[800]
                                : Colors.orange[900],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (_role == 'admin' && !isAnotacion) ...[
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Builder(
                  builder: (context) {
                    final bool inCarousel = item['show_in_carousel'] != false;
                    return InkWell(
                      onTap: () => _toggleCarouselVisibility(index),
                      borderRadius: BorderRadius.circular(14),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: inCarousel
                              ? RecreaTheme.turquesaSuave
                              : RecreaTheme.fondoBase,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: inCarousel
                                ? RecreaTheme.turquesa
                                : RecreaTheme.bordeClaro,
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              inCarousel
                                  ? Icons.view_carousel_rounded
                                  : Icons.visibility_off_rounded,
                              size: 15,
                              color: inCarousel
                                  ? RecreaTheme.turquesa
                                  : RecreaTheme.textoMudo,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              inCarousel
                                  ? 'Visible en carrusel (Quitar)'
                                  : 'Oculto en carrusel (Mostrar)',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: inCarousel
                                    ? RecreaTheme.turquesa
                                    : RecreaTheme.textoMudo,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
