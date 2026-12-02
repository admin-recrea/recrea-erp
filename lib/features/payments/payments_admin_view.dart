import 'package:flutter/material.dart';
import 'package:recrea_app/core/network/cloudinary_service.dart';
import 'package:recrea_app/core/utils/receipt_pdf_service.dart';
import 'package:recrea_app/core/widgets/auto_collapse_fab.dart';
import 'package:recrea_app/core/widgets/media_preview_dialog.dart';
import 'package:recrea_app/core/widgets/searchable_picker_field.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_theme.dart';
import '../../core/utils/error_translator.dart';

class PaymentsAdminView extends StatefulWidget {
  const PaymentsAdminView({super.key});

  @override
  State createState() => _PaymentsAdminViewState();
}

class _PaymentsAdminViewState extends State<PaymentsAdminView>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _supabase = Supabase.instance.client;

  bool _isLoading = true;
  List _payments = [];
  List _students = [];
  List _classrooms = [];
  Map<String, Map<String, dynamic>> _parentByStudentId = {};
  String _voucherStatusFilter = 'TODOS'; // 'TODOS', 'EN_REVISION', 'PENDIENTE', 'RECHAZADO'
  RealtimeChannel? _paymentsChannel;

  static const List<String> _conceptsList = [
    'Pensión Enero',
    'Pensión Febrero',
    'Pensión Marzo',
    'Pensión Abril',
    'Pensión Mayo',
    'Pensión Junio',
    'Pensión Julio',
    'Pensión Agosto',
    'Pensión Septiembre',
    'Pensión Octubre',
    'Pensión Noviembre',
    'Pensión Diciembre',
    'Matrícula 2026',
    'Terapia / Taller Extra',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
    _subscribeRealtimePayments();
  }

  void _subscribeRealtimePayments() {
    _paymentsChannel = _supabase
        .channel('admin_payments_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'payments',
          callback: (_) {
            if (mounted) _loadData();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_paymentsChannel != null) {
      _supabase.removeChannel(_paymentsChannel!);
    }
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (_payments.isEmpty && _classrooms.isEmpty) {
      setState(() => _isLoading = true);
    }
    try {
      final results = await Future.wait<dynamic>([
        _supabase.from('classrooms').select('*').order('id'),
        _supabase
            .from('students')
            .select('id, first_names, last_names, dni, classroom_id, classrooms(name)')
            .order('first_names'),
        _supabase
            .from('payments')
            .select('*, students(first_names, last_names, dni, classroom_id, classrooms(name))')
            .order('created_at', ascending: false),
        _supabase
            .from('student_parents')
            .select('student_id, profiles(id, full_name, phone)'),
      ]);

      final Map<String, Map<String, dynamic>> parentMap = {};
      for (final row in (results[3] as List)) {
        final stId = row['student_id']?.toString();
        final p = row['profiles'];
        if (stId != null && p != null) {
          parentMap[stId] = Map<String, dynamic>.from(p);
        }
      }

      if (mounted) {
        setState(() {
          _classrooms = List.from(results[0]);
          _students = List.from(results[1]);
          _payments = List.from(results[2]);
          _parentByStudentId = parentMap;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorTranslator.translate(e, fallback: 'No se pudieron cargar los pagos.')), backgroundColor: RecreaTheme.rosa),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _updateStatus(dynamic paymentId, String newStatus) async {
    try {
      final Map<String, dynamic> updateData = {'status': newStatus};
      if (newStatus == 'PAGADO') {
        updateData['validated_at'] = DateTime.now().toUtc().toIso8601String();
      }

      await _supabase.from('payments').update(updateData).eq('id', paymentId);
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              newStatus == 'PAGADO'
                  ? '¡Pago aprobado y recibo habilitado!'
                  : 'Voucher marcado como observado/rechazado',
            ),
            backgroundColor:
                newStatus == 'PAGADO' ? RecreaTheme.verde : RecreaTheme.rosa,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo completar la operación.')), backgroundColor: RecreaTheme.rosa),
        );
      }
    }
  }

  void _openVoucherPreview(Map<String, dynamic> payment) {
    final url = payment['voucher_url']?.toString();
    if (url == null || url.isEmpty) return;

    final st = payment['students'];
    final stName = st != null
        ? '${st['first_names'] ?? ''} ${st['last_names'] ?? ''}'.trim()
        : 'Alumno';
    final concept = payment['concept']?.toString() ?? 'Pago';
    final status = payment['status']?.toString() ?? 'EN_REVISION';

    MediaPreviewDialog.show(
      context,
      title: '$stName • $concept (S/ ${payment['amount']})',
      url: url,
      bottomActionBuilder: status != 'PAGADO'
          ? (dialogCtx) => Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: RecreaTheme.rosa,
                      side: const BorderSide(color: RecreaTheme.rosa),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: () {
                      Navigator.of(dialogCtx).pop();
                      _updateStatus(payment['id'], 'RECHAZADO');
                    },
                    icon: const Icon(Icons.cancel_rounded, size: 18),
                    label: const Text('Observar / Rechazar', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: RecreaTheme.verde,
                      foregroundColor: RecreaTheme.blanco,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: () {
                      Navigator.of(dialogCtx).pop();
                      _updateStatus(payment['id'], 'PAGADO');
                    },
                    icon: const Icon(Icons.check_circle_rounded, size: 18),
                    label: const Text('Aprobar Pago', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              )
          : null,
    );
  }

  Future<void> _sendPaymentWhatsAppReminder(Map<String, dynamic> payment) async {
    final stId = payment['student_id']?.toString() ?? '';
    final parent = _parentByStudentId[stId];
    final phone = parent?['phone']?.toString() ?? '';
    if (phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El apoderado no tiene número de celular registrado.'),
          backgroundColor: RecreaTheme.amarillo,
        ),
      );
      return;
    }

    final st = payment['students'];
    final stName = st != null
        ? '${st['first_names'] ?? ''} ${st['last_names'] ?? ''}'.trim()
        : 'su pequeño(a)';
    final parentName = parent?['full_name']?.toString() ?? 'Familia Recrea';
    final concept = payment['concept']?.toString() ?? 'Pensión';
    final amount = payment['amount']?.toString() ?? '';
    final status = payment['status']?.toString() ?? 'PENDIENTE';

    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9]'), '');
    final fullPhone = cleanPhone.startsWith('51') ? cleanPhone : '51$cleanPhone';

    final String message = status == 'RECHAZADO'
        ? 'Hola $parentName, le saludamos de RECREA. El comprobante enviado para "$concept" (S/ $amount) de $stName presenta una observación. Por favor adjúntelo nuevamente en la app.'
        : 'Hola $parentName, le saludamos de RECREA para recordarle el pago pendiente de "$concept" (S/ $amount) correspondiente a $stName. Puede subir su voucher desde la app RECREA.';

    final uri = Uri.parse('https://wa.me/$fullPhone?text=${Uri.encodeComponent(message)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _confirmDeletePayment(Map<String, dynamic> payment) async {
    final st = payment['students'];
    final stName = st != null
        ? '${st['first_names'] ?? ''} ${st['last_names'] ?? ''}'.trim()
        : 'este alumno';
    final concept = payment['concept']?.toString() ?? 'Cobro';
    bool isDeleting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text(
            '¿Eliminar registro de pago?',
            style: TextStyle(fontWeight: FontWeight.bold, color: RecreaTheme.rosa),
          ),
          content: Text(
            'Se eliminará el cargo "$concept" (S/ ${payment['amount']}) de $stName.',
            style: const TextStyle(color: RecreaTheme.oscuro, fontSize: 13.5),
          ),
          actions: [
            TextButton(
              onPressed: isDeleting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar', style: TextStyle(color: RecreaTheme.textoMudo)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: RecreaTheme.rosa,
                foregroundColor: Colors.white,
              ),
              onPressed: isDeleting
                  ? null
                  : () async {
                      setDialogState(() => isDeleting = true);
                      try {
                        await _supabase
                            .from('payments')
                            .delete()
                            .eq('id', payment['id']);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _loadData();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Registro de pago eliminado.'),
                              backgroundColor: RecreaTheme.oscuro,
                            ),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                ErrorTranslator.translate(
                                  e,
                                  fallback: 'No se pudo eliminar el registro.',
                                ),
                              ),
                              backgroundColor: RecreaTheme.rosa,
                            ),
                          );
                        }
                      } finally {
                        if (ctx.mounted) setDialogState(() => isDeleting = false);
                      }
                    },
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(isDeleting ? 'Eliminando...' : 'Eliminar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showBulkChargeDialog() async {
    if (_students.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No hay alumnos matriculados.'),
          backgroundColor: RecreaTheme.amarillo,
        ),
      );
      return;
    }

    String selectedConcept = 'Pensión Marzo';
    final amountCtrl = TextEditingController(text: '350.00');
    int? targetClassroomId; // null = Todas las aulas
    bool isGenerating = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: RecreaTheme.rosa),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Emitir Cobro Masivo de Pensión',
                  style: TextStyle(fontWeight: FontWeight.bold, color: RecreaTheme.oscuro, fontSize: 18),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Genera automáticamente la cuota en estado PENDIENTE para todos los alumnos del aula seleccionada (evita duplicar si el alumno ya tiene ese concepto).',
                    style: TextStyle(fontSize: 12.5, color: RecreaTheme.textoMudo, height: 1.35),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int?>(
                    value: targetClassroomId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Aulas Destino'),
                    items: [
                      DropdownMenuItem<int?>(
                        value: null,
                        child: Text(
                          'Todas las Aulas (${_students.length} alumnos)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ..._classrooms.map((c) {
                        final count = _students.where((s) => s['classroom_id'] == c['id']).length;
                        return DropdownMenuItem<int?>(
                          value: c['id'] as int,
                          child: Text(
                            '${c['name']} ($count alumnos)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }),
                    ],
                    onChanged: (val) => setDialogState(() => targetClassroomId = val),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedConcept,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Concepto / Mes'),
                    items: _conceptsList.map((c) {
                      return DropdownMenuItem<String>(
                        value: c,
                        child: Text(c, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (val) => setDialogState(() => selectedConcept = val ?? selectedConcept),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Monto por Alumno (S/)'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isGenerating ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar', style: TextStyle(color: RecreaTheme.textoMudo)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: RecreaTheme.rosa),
              onPressed: isGenerating
                  ? null
                  : () async {
                      final amount = double.tryParse(amountCtrl.text.trim()) ?? 350.0;
                      setDialogState(() => isGenerating = true);

                      try {
                        final targetStudents = targetClassroomId == null
                            ? _students
                            : _students.where((s) => s['classroom_id'] == targetClassroomId).toList();

                        final existingForConcept = _payments
                            .where((p) =>
                                (p['concept']?.toString() ?? '').toLowerCase() ==
                                selectedConcept.toLowerCase())
                            .map((p) => p['student_id'].toString())
                            .toSet();

                        final List<Map<String, dynamic>> rowsToInsert = [];
                        for (final st in targetStudents) {
                          final stId = st['id'].toString();
                          if (!existingForConcept.contains(stId)) {
                            rowsToInsert.add({
                              'student_id': st['id'],
                              'concept': selectedConcept,
                              'amount': amount,
                              'payment_method': 'Por definir',
                              'status': 'PENDIENTE',
                            });
                          }
                        }

                        if (rowsToInsert.isNotEmpty) {
                          await _supabase.from('payments').insert(rowsToInsert);
                        }

                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _loadData();

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                rowsToInsert.isEmpty
                                    ? 'Todos los alumnos seleccionados ya tenían "$selectedConcept" registrado.'
                                    : '¡Se generaron ${rowsToInsert.length} cobros de "$selectedConcept"!',
                              ),
                              backgroundColor: rowsToInsert.isEmpty
                                  ? RecreaTheme.amarillo
                                  : RecreaTheme.verde,
                            ),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo completar la operación.')), backgroundColor: RecreaTheme.rosa),
                          );
                        }
                      } finally {
                        if (ctx.mounted) setDialogState(() => isGenerating = false);
                      }
                    },
              icon: isGenerating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 18),
              label: Text(isGenerating ? 'Generando...' : 'Generar Cobros'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateChargeDialog() async {
    if (_students.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Matricula al menos un alumno primero.'),
          backgroundColor: RecreaTheme.amarillo,
        ),
      );
      return;
    }

    String selectedConcept = 'Pensión Marzo';
    final amountCtrl = TextEditingController(text: '350.00');
    final opNumberCtrl = TextEditingController();
    String? selectedStudentId;
    String selectedStatus = 'PAGADO';
    String selectedMethod = 'Efectivo';
    String? uploadedVoucherUrl;
    bool isUploadingVoucher = false;

    final studentItems = _students.map((s) {
      final fullName = '${s['first_names'] ?? ''} ${s['last_names'] ?? ''}'.trim();
      final dni = s['dni']?.toString() ?? '';
      final room = s['classrooms']?['name']?.toString() ?? '';
      final subtitleParts = <String>[];
      if (dni.isNotEmpty) subtitleParts.add('DNI: $dni');
      if (room.isNotEmpty) subtitleParts.add(room);
      return SearchablePickerItem(
        id: s['id'].toString(),
        title: fullName,
        subtitle: subtitleParts.join(' • '),
        searchText: '$fullName $dni $room',
      );
    }).toList();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text(
            'Registrar Cobro / Pago Individual',
            style: TextStyle(fontWeight: FontWeight.bold, color: RecreaTheme.oscuro),
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SearchablePickerField(
                    label: 'Buscar Alumno (Nombre, Apellido, DNI o Aula)',
                    hintText: 'Ej: Dylan, 76543210, 3 Años...',
                    items: studentItems,
                    selectedId: selectedStudentId,
                    onSelected: (val) =>
                        setDialogState(() => selectedStudentId = val),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedConcept,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Concepto / Mes'),
                    items: _conceptsList.map((c) {
                      return DropdownMenuItem<String>(
                        value: c,
                        child: Text(c, overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (val) =>
                        setDialogState(() => selectedConcept = val ?? selectedConcept),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Monto (S/)'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedMethod,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Medio de Pago'),
                    items: const [
                      DropdownMenuItem(value: 'Efectivo', child: Text('Efectivo', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'Yape', child: Text('Yape / Plin', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'BCP', child: Text('Transferencia BCP', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'Interbank', child: Text('Transferencia Interbank', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'POS', child: Text('POS / Tarjeta', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (val) =>
                        setDialogState(() => selectedMethod = val ?? 'Efectivo'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: opNumberCtrl,
                    decoration: const InputDecoration(labelText: 'N° Operación (Opcional)'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedStatus,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Estado Inicial'),
                    items: const [
                      DropdownMenuItem(value: 'PENDIENTE', child: Text('Pendiente de Pago', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'EN_REVISION', child: Text('En Revisión (Por aprobar)', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'PAGADO', child: Text('Pagado Directo', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (val) =>
                        setDialogState(() => selectedStatus = val ?? 'PAGADO'),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        side: BorderSide(
                          color: uploadedVoucherUrl != null
                              ? RecreaTheme.verde
                              : RecreaTheme.turquesa,
                          width: 1.4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: isUploadingVoucher
                          ? null
                          : () async {
                              setDialogState(() => isUploadingVoucher = true);
                              final url = await CloudinaryService.pickAndUploadImage();
                              setDialogState(() {
                                if (url != null) uploadedVoucherUrl = url;
                                isUploadingVoucher = false;
                              });
                            },
                      icon: isUploadingVoucher
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: RecreaTheme.turquesa,
                              ),
                            )
                          : Icon(
                              uploadedVoucherUrl != null
                                  ? Icons.check_circle_rounded
                                  : Icons.cloud_upload_rounded,
                              color: uploadedVoucherUrl != null
                                  ? RecreaTheme.verde
                                  : RecreaTheme.turquesa,
                            ),
                      label: Text(
                        isUploadingVoucher
                            ? 'Subiendo voucher...'
                            : (uploadedVoucherUrl != null
                                ? 'Voucher adjuntado (Cambiar)'
                                : 'Subir Foto de Voucher (Opcional)'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: uploadedVoucherUrl != null
                              ? Colors.green[800]
                              : RecreaTheme.turquesa,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar', style: TextStyle(color: RecreaTheme.textoMudo)),
            ),
            ElevatedButton(
              onPressed: isUploadingVoucher
                  ? null
                  : () async {
                      if (selectedStudentId == null || selectedStudentId!.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Busca y selecciona un alumno primero.'),
                            backgroundColor: RecreaTheme.amarillo,
                          ),
                        );
                        return;
                      }
                      if (amountCtrl.text.trim().isEmpty) return;
                      try {
                        final opNumberText = opNumberCtrl.text.trim();

                        final insertData = {
                          'student_id': selectedStudentId,
                          'concept': selectedConcept,
                          'amount': double.tryParse(amountCtrl.text.trim()) ?? 0.0,
                          'payment_method': selectedMethod,
                          'operation_number': opNumberText.isEmpty ? null : opNumberText,
                          'voucher_url': uploadedVoucherUrl,
                          'status': selectedStatus,
                        };

                        if (selectedStatus == 'PAGADO') {
                          insertData['validated_at'] =
                              DateTime.now().toUtc().toIso8601String();
                        }

                        await _supabase.from('payments').insert(insertData);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _loadData();
                      } catch (e) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo guardar el registro de pago.')),
                            backgroundColor: RecreaTheme.rosa,
                          ),
                        );
                      }
                    },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pendingList = _payments.where((p) => p['status'] != 'PAGADO').toList();
    final approvedList = _payments.where((p) => p['status'] == 'PAGADO').toList();

    return Scaffold(
      backgroundColor: RecreaTheme.fondoBase,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: RecreaTheme.turquesa))
          : NestedScrollView(
              floatHeaderSlivers: true,
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                SliverAppBar(
                  primary: false,
                  automaticallyImplyLeading: false,
                  floating: true,
                  snap: true,
                  pinned: false,
                  elevation: 0,
                  backgroundColor: RecreaTheme.fondoBase,
                  toolbarHeight: 56,
                  title: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Gestión de Tesorería',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: RecreaTheme.oscuro,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          backgroundColor: RecreaTheme.rosaSuave,
                          foregroundColor: RecreaTheme.rosa,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: _showBulkChargeDialog,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                        label: Text(
                          MediaQuery.of(context).size.width < 430
                              ? 'Cobro Masivo'
                              : 'Cobro Masivo por Aula',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ],
                  ),
                  bottom: TabBar(
                    controller: _tabController,
                    indicatorColor: RecreaTheme.turquesa,
                    indicatorWeight: 3,
                    labelColor: RecreaTheme.turquesa,
                    unselectedLabelColor: RecreaTheme.textoMudo,
                    labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    tabs: [
                      Tab(
                        height: 44,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.pending_actions_rounded, size: 18),
                            const SizedBox(width: 6),
                            Text('Por Validar (${pendingList.length})'),
                          ],
                        ),
                      ),
                      Tab(
                        height: 44,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.folder_shared_rounded, size: 18),
                            const SizedBox(width: 6),
                            Text('Pagados (${approvedList.length})'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              body: TabBarView(
                controller: _tabController,
                children: [
                  _buildPendingPaymentsGrid(pendingList),
                  _buildApprovedByClassroomView(approvedList),
                ],
              ),
            ),
      floatingActionButton: AutoCollapseFab(
        label: 'Registrar Pago',
        expandedIcon: Icons.add_card_rounded,
        onPressed: _showCreateChargeDialog,
      ),
    );
  }

  // PESTAÑA 1: VOUCHERS PENDIENTES POR VALIDAR CON FILTRO POR ESTADO
  Widget _buildPendingPaymentsGrid(List list) {
    final int countAll = list.length;
    final int countReview = list.where((p) => p['status'] == 'EN_REVISION').length;
    final int countPending = list.where((p) => p['status'] == 'PENDIENTE').length;
    final int countRejected = list.where((p) => p['status'] == 'RECHAZADO').length;

    final List filteredList = list.where((p) {
      if (_voucherStatusFilter == 'TODOS') return true;
      return (p['status']?.toString() ?? '') == _voucherStatusFilter;
    }).toList();

    return LayoutBuilder(builder: (context, constraints) {
      final bool isMobile = constraints.maxWidth < 680;
      int columns = constraints.maxWidth > 1200
          ? 3
          : constraints.maxWidth > 750
              ? 2
              : 1;
      final double hPad = columns == 1 ? 16 : 24;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 6),
            child: isMobile
                ? Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: RecreaTheme.blanco,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: RecreaTheme.bordeClaro, width: 1.4),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _voucherStatusFilter,
                        isExpanded: true,
                        borderRadius: BorderRadius.circular(16),
                        icon: const Icon(Icons.keyboard_arrow_down_rounded, color: RecreaTheme.turquesa),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: RecreaTheme.oscuro,
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'TODOS',
                            child: Text('Todos por validar ($countAll)', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: 'EN_REVISION',
                            child: Text('En Revisión ($countReview)', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: 'PENDIENTE',
                            child: Text('Pendientes sin voucher ($countPending)', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: 'RECHAZADO',
                            child: Text('Observados / Rechazados ($countRejected)', overflow: TextOverflow.ellipsis),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _voucherStatusFilter = val);
                        },
                      ),
                    ),
                  )
                : Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      _buildVoucherFilterChip(
                        label: 'Todos ($countAll)',
                        value: 'TODOS',
                        color: RecreaTheme.turquesa,
                        icon: Icons.filter_list_rounded,
                      ),
                      _buildVoucherFilterChip(
                        label: 'En Revisión ($countReview)',
                        value: 'EN_REVISION',
                        color: RecreaTheme.amarillo,
                        icon: Icons.hourglass_top_rounded,
                      ),
                      _buildVoucherFilterChip(
                        label: 'Pendientes ($countPending)',
                        value: 'PENDIENTE',
                        color: RecreaTheme.textoMudo,
                        icon: Icons.pending_actions_rounded,
                      ),
                      _buildVoucherFilterChip(
                        label: 'Observados ($countRejected)',
                        value: 'RECHAZADO',
                        color: RecreaTheme.rosa,
                        icon: Icons.error_outline_rounded,
                      ),
                    ],
                  ),
          ),
          Expanded(
            child: filteredList.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.check_circle_outline_rounded, size: 72, color: RecreaTheme.bordeClaro),
                        const SizedBox(height: 14),
                        Text(
                          _voucherStatusFilter == 'TODOS'
                              ? '¡Todo al día! No hay vouchers por revisar.'
                              : 'No hay registros en el estado seleccionado.',
                          style: const TextStyle(
                            color: RecreaTheme.textoMudo,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    color: RecreaTheme.turquesa,
                    onRefresh: _loadData,
                    child: GridView.builder(
                      padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 90),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisExtent: 205,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: 16,
                      ),
                      itemCount: filteredList.length,
                      itemBuilder: (context, i) {
                        final p = Map<String, dynamic>.from(filteredList[i]);
                        final student = p['students'];
                        final studentName = student != null
                            ? '${student['first_names']} ${student['last_names']}'
                            : 'Alumno';
                        final concept = p['concept']?.toString() ?? 'Pensión';
                        final amount = p['amount']?.toString() ?? '0.00';
                        final opNumber = p['operation_number']?.toString() ?? 'Sin código';
                        final status = p['status']?.toString() ?? 'EN_REVISION';
                        final voucherUrl = p['voucher_url']?.toString();
                        final stId = p['student_id']?.toString() ?? '';
                        final hasParentPhone =
                            (_parentByStudentId[stId]?['phone']?.toString().isNotEmpty ?? false);

                        return Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: RecreaTheme.blanco,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: status == 'EN_REVISION'
                                  ? RecreaTheme.amarillo.withValues(alpha: 0.6)
                                  : RecreaTheme.bordeClaro,
                              width: 1.5,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: status == 'RECHAZADO'
                                          ? RecreaTheme.rosaSuave
                                          : status == 'PENDIENTE'
                                              ? RecreaTheme.fondoBase
                                              : RecreaTheme.amarilloSuave,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      status == 'EN_REVISION'
                                          ? 'EN REVISIÓN'
                                          : status == 'RECHAZADO'
                                              ? 'OBSERVADO'
                                              : status,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: status == 'RECHAZADO'
                                            ? RecreaTheme.rosa
                                            : status == 'PENDIENTE'
                                                ? RecreaTheme.textoMudo
                                                : Colors.orange[900],
                                      ),
                                    ),
                                  ),
                                  Text(
                                    'S/ $amount',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: RecreaTheme.turquesa,
                                    ),
                                  ),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    studentName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                      color: RecreaTheme.oscuro,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '$concept • Op: $opNumber',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: RecreaTheme.textoMudo,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  if (voucherUrl != null && voucherUrl.isNotEmpty)
                                    InkWell(
                                      onTap: () => _openVoucherPreview(p),
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: RecreaTheme.turquesaSuave,
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: const Row(
                                          children: [
                                            Icon(Icons.zoom_in_rounded, color: RecreaTheme.turquesa, size: 16),
                                            SizedBox(width: 6),
                                            Text(
                                              'Ver Voucher',
                                              style: TextStyle(
                                                color: RecreaTheme.turquesa,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  else
                                    const Text(
                                      'Sin voucher aún',
                                      style: TextStyle(fontSize: 12, color: RecreaTheme.textoMudo),
                                    ),
                                  Row(
                                    children: [
                                      IconButton(
                                        onPressed: () => _confirmDeletePayment(p),
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          color: RecreaTheme.textoMudo,
                                          size: 20,
                                        ),
                                        tooltip: 'Eliminar cobro erróneo',
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.symmetric(horizontal: 6),
                                      ),
                                      if (hasParentPhone)
                                        IconButton(
                                          onPressed: () => _sendPaymentWhatsAppReminder(p),
                                          icon: const Icon(Icons.chat_rounded, color: RecreaTheme.turquesa, size: 22),
                                          tooltip: 'Recordar por WhatsApp',
                                          constraints: const BoxConstraints(),
                                          padding: const EdgeInsets.symmetric(horizontal: 6),
                                        ),
                                      IconButton(
                                        onPressed: () => _updateStatus(p['id'], 'RECHAZADO'),
                                        icon: const Icon(Icons.cancel_rounded, color: RecreaTheme.rosa, size: 25),
                                        tooltip: 'Rechazar / Observar',
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.symmetric(horizontal: 6),
                                      ),
                                      IconButton(
                                        onPressed: () => _updateStatus(p['id'], 'PAGADO'),
                                        icon: const Icon(Icons.check_circle_rounded, color: RecreaTheme.verde, size: 25),
                                        tooltip: 'Aprobar Pago',
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.only(left: 6),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      );
    });
  }

  Widget _buildVoucherFilterChip({
    required String label,
    required String value,
    required Color color,
    required IconData icon,
  }) {
    final bool isSelected = _voucherStatusFilter == value;
    return InkWell(
      onTap: () => setState(() => _voucherStatusFilter = value),
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? color : RecreaTheme.blanco,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? color : RecreaTheme.bordeClaro,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? RecreaTheme.blanco : color,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
                color: isSelected ? RecreaTheme.blanco : RecreaTheme.oscuro,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // PESTAÑA 2: JERARQUÍA AULA -> ALUMNOS -> PAGOS DEL AÑO ESCOLAR
  Widget _buildApprovedByClassroomView(List approvedPayments) {
    if (_classrooms.isEmpty) {
      return const Center(
        child: Text('No hay aulas registradas.', style: TextStyle(color: RecreaTheme.textoMudo)),
      );
    }

    return RefreshIndicator(
      color: RecreaTheme.turquesa,
      onRefresh: _loadData,
      child: ListView.builder(
        padding: const EdgeInsets.all(24),
        itemCount: _classrooms.length,
        itemBuilder: (context, index) {
          final classroom = _classrooms[index];
          final int classroomId = classroom['id'] as int;
          final bool isRegular = classroom['type'] == 'regular';
          final String classroomName = classroom['name'].toString();

          final roomStudents =
              _students.where((s) => s['classroom_id'] == classroomId).toList();

          int roomTotalPayments = 0;
          for (var st in roomStudents) {
            roomTotalPayments += approvedPayments
                .where((p) => p['student_id'].toString() == st['id'].toString())
                .length;
          }

          return Container(
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: RecreaTheme.blanco,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: RecreaTheme.bordeClaro, width: 1.2),
            ),
            child: Theme(
              data: Theme.of(context).copyWith(
                dividerColor: Colors.transparent,
                hoverColor: Colors.transparent,
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
              ),
              child: ExpansionTile(
                key: PageStorageKey<String>('pago_aula_$classroomId'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                collapsedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                initiallyExpanded: false,
                tilePadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isRegular ? RecreaTheme.turquesaSuave : RecreaTheme.rosaSuave,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    isRegular ? Icons.meeting_room_rounded : Icons.extension_rounded,
                    color: isRegular ? RecreaTheme.turquesa : RecreaTheme.rosa,
                  ),
                ),
                title: Text(
                  classroomName,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: RecreaTheme.oscuro),
                ),
                subtitle: Text(
                  '${roomStudents.length} alumnos matriculados • $roomTotalPayments pagos registrados',
                  style: const TextStyle(fontSize: 12, color: RecreaTheme.textoMudo, fontWeight: FontWeight.w600),
                ),
                children: roomStudents.isEmpty
                    ? [
                        const Padding(
                          padding: EdgeInsets.all(16.0),
                          child: Text('No hay alumnos en esta aula.', style: TextStyle(color: RecreaTheme.textoMudo)),
                        )
                      ]
                    : roomStudents.map((student) {
                        final studentPayments = approvedPayments
                            .where((p) => p['student_id'].toString() == student['id'].toString())
                            .toList();

                        double totalPaid = 0;
                        for (var p in studentPayments) {
                          totalPaid += double.tryParse(p['amount'].toString()) ?? 0.0;
                        }

                        final fullName = '${student['first_names']} ${student['last_names']}';

                        return Container(
                          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          decoration: BoxDecoration(
                            color: RecreaTheme.fondoBase,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: RecreaTheme.bordeClaro),
                          ),
                          child: Theme(
                            data: Theme.of(context).copyWith(
                              dividerColor: Colors.transparent,
                              hoverColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                            ),
                            child: ExpansionTile(
                              key: PageStorageKey<String>('pago_estudiante_${student['id']}'),
                              initiallyExpanded: false,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              collapsedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                              leading: CircleAvatar(
                                radius: 16,
                                backgroundColor: RecreaTheme.turquesa,
                                child: Text(
                                  student['first_names'][0].toString().toUpperCase(),
                                  style: const TextStyle(color: RecreaTheme.blanco, fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                              ),
                              title: Text(
                                fullName,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: RecreaTheme.oscuro),
                              ),
                              subtitle: Text(
                                'DNI: ${student['dni']} • ${studentPayments.length} pagos aprobados',
                                style: const TextStyle(fontSize: 11, color: RecreaTheme.textoMudo),
                              ),
                              trailing: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: RecreaTheme.verdeSuave,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  'Total: S/ ${totalPaid.toStringAsFixed(0)}',
                                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Colors.green[800]),
                                ),
                              ),
                              children: studentPayments.isEmpty
                                  ? [
                                      const Padding(
                                        padding: EdgeInsets.all(12.0),
                                        child: Text('Sin pagos aprobados aún.', style: TextStyle(fontSize: 12, color: RecreaTheme.textoMudo)),
                                      )
                                    ]
                                  : studentPayments.map((rawP) {
                                      final p = Map<String, dynamic>.from(rawP);
                                      final voucherUrl = p['voucher_url']?.toString();

                                      return Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                        decoration: const BoxDecoration(
                                          color: RecreaTheme.blanco,
                                          border: Border(top: BorderSide(color: RecreaTheme.bordeClaro, width: 0.8)),
                                        ),
                                        child: Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            const Padding(
                                              padding: EdgeInsets.only(top: 2),
                                              child: Icon(Icons.verified_rounded, color: RecreaTheme.verde, size: 18),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    p['concept']?.toString() ?? 'Pensión',
                                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: RecreaTheme.oscuro),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    'Medio: ${p['payment_method'] ?? 'Transferencia'}  •  Op: ${p['operation_number'] ?? '-'}',
                                                    style: const TextStyle(fontSize: 11, color: RecreaTheme.textoMudo, fontWeight: FontWeight.w600),
                                                  ),
                                                  Text(
                                                    'Enviado: ${p['created_at'] != null ? DateFormat('dd/MM/yyyy HH:mm').format(DateTime.parse(p['created_at'].toString()).toLocal()) : ''}',
                                                    style: const TextStyle(fontSize: 11, color: RecreaTheme.textoMudo),
                                                  ),
                                                  if (p['validated_at'] != null)
                                                    Text(
                                                      'Validado: ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.parse(p['validated_at'].toString()).toLocal())}',
                                                      style: TextStyle(fontSize: 11, color: Colors.green[700], fontWeight: FontWeight.bold),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            Column(
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  'S/ ${p['amount']}',
                                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: RecreaTheme.turquesa),
                                                ),
                                                const SizedBox(height: 6),
                                                Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    if (voucherUrl != null && voucherUrl.isNotEmpty)
                                                      IconButton(
                                                        icon: const Icon(Icons.zoom_in_rounded, size: 20, color: RecreaTheme.turquesa),
                                                        tooltip: 'Ver Voucher',
                                                        constraints: const BoxConstraints(),
                                                        padding: const EdgeInsets.only(right: 10),
                                                        onPressed: () => _openVoucherPreview(p),
                                                      ),
                                                    IconButton(
                                                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 20, color: RecreaTheme.rosa),
                                                      tooltip: 'Descargar Recibo PDF',
                                                      constraints: const BoxConstraints(),
                                                      padding: EdgeInsets.zero,
                                                      onPressed: () => ReceiptPdfService.printReceipt(
                                                        payment: p,
                                                        studentName: fullName,
                                                        studentDni: student['dni']?.toString(),
                                                        classroomName: classroomName,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                            ),
                          ),
                        );
                      }).toList(),
              ),
            ),
          );
        },
      ),
    );
  }
}
