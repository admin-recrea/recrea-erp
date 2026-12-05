import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_theme.dart';
import '../../core/network/cloudinary_service.dart';
import '../../core/utils/error_translator.dart';
import '../../core/utils/carnet_pdf_service.dart';
import '../../core/widgets/auto_collapse_fab.dart';
import '../../core/widgets/media_preview_dialog.dart';
import '../../core/widgets/searchable_picker_field.dart';

class EnrollmentScreen extends StatefulWidget {
  const EnrollmentScreen({super.key});

  @override
  State<EnrollmentScreen> createState() => _EnrollmentScreenState();
}

class _EnrollmentScreenState extends State<EnrollmentScreen>
    with SingleTickerProviderStateMixin {
  String _role = 'admin';
  late TabController _tabController;
  final _supabase = Supabase.instance.client;

  bool _isLoading = true;
  bool _showOnlyMissingDocs = false;
  String? _updatingStudentId;
  List _classrooms = [];
  List _teachers = [];
  List _parents = [];
  List _students = [];
  Map<String, Map<String, dynamic>> _parentByStudentId = {};

  final Set<String> _selectedStudentIdsForPrint = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadInitialData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _printSelectedCarnets() {
    final selectedStudents = _students
        .where((s) => _selectedStudentIdsForPrint.contains(s['id'].toString()))
        .toList();

    if (selectedStudents.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona al menos un alumno para imprimir.'),
          backgroundColor: RecreaTheme.amarillo,
        ),
      );
      return;
    }

    CarnetPdfService.printCarnets(selectedStudents);
  }

  Future<void> _showAssignTeacherDialog(Map room) async {
    final int roomId = room['id'];
    final nameCtrl = TextEditingController(text: room['name']?.toString() ?? '');
    String selectedType = (room['type']?.toString() ?? 'regular');
    String? selectedTeacherId = room['teacher_id']?.toString();
    final int roomStudentsCount =
        _students.where((s) => s['classroom_id'] == roomId).length;

    await showDialog(
      context: context,
      builder: (ctx) {
        bool isSaving = false;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: RecreaTheme.blanco,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: const Text(
                'Editar Aula',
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
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nombre del Aula',
                          prefixIcon: Icon(Icons.meeting_room_rounded, color: RecreaTheme.turquesa),
                        ),
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String>(
                        value: selectedType,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Modalidad / Turno',
                          prefixIcon: Icon(Icons.schedule_rounded, color: RecreaTheme.turquesa),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'regular',
                            child: Text('Regular (Turno Mañana)', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: 'terapia',
                            child: Text('Terapia / Taller (Tarde)', overflow: TextOverflow.ellipsis),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) setDialogState(() => selectedType = val);
                        },
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String?>(
                        value: selectedTeacherId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Maestra asignada',
                          prefixIcon: Icon(
                            Icons.person_4_rounded,
                            color: RecreaTheme.turquesa,
                          ),
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text(
                              'Sin maestra asignada',
                              style: TextStyle(color: RecreaTheme.textoMudo),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ..._teachers.map((t) {
                            return DropdownMenuItem<String?>(
                              value: t['id'].toString(),
                              child: Text(
                                t['full_name']?.toString() ?? 'Sin nombre',
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }),
                        ],
                        onChanged: (val) {
                          setDialogState(() => selectedTeacherId = val);
                        },
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                if (roomStudentsCount == 0)
                  TextButton.icon(
                    onPressed: isSaving
                        ? null
                        : () async {
                            setDialogState(() => isSaving = true);
                            try {
                              await _supabase.from('classrooms').delete().eq('id', roomId);
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Aula eliminada correctamente.'),
                                    backgroundColor: RecreaTheme.oscuro,
                                  ),
                                );
                                _loadInitialData();
                              }
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo eliminar el aula.')),
                                    backgroundColor: RecreaTheme.rosa,
                                  ),
                                );
                              }
                              if (ctx.mounted) setDialogState(() => isSaving = false);
                            }
                          },
                    icon: const Icon(Icons.delete_outline_rounded, color: RecreaTheme.rosa, size: 18),
                    label: const Text('Eliminar', style: TextStyle(color: RecreaTheme.rosa, fontWeight: FontWeight.bold)),
                  ),
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text(
                    'Cancelar',
                    style: TextStyle(color: RecreaTheme.textoMudo),
                  ),
                ),
                ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (nameCtrl.text.trim().isEmpty) return;
                          setDialogState(() => isSaving = true);
                          try {
                            await _supabase
                                .from('classrooms')
                                .update({
                                  'name': nameCtrl.text.trim(),
                                  'type': selectedType,
                                  'teacher_id': selectedTeacherId,
                                })
                                .eq('id', roomId);

                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Aula actualizada correctamente'),
                                  backgroundColor: RecreaTheme.verde,
                                ),
                              );
                              _loadInitialData();
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo guardar el registro.')),
                                  backgroundColor: RecreaTheme.rosa,
                                ),
                              );
                            }
                          } finally {
                            if (ctx.mounted) setDialogState(() => isSaving = false);
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: RecreaTheme.turquesa,
                    foregroundColor: RecreaTheme.blanco,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text(
                          'Guardar Cambios',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _loadInitialData() async {
    if (_classrooms.isEmpty && _students.isEmpty) {
      setState(() => _isLoading = true);
    }
    try {
      final user = _supabase.auth.currentUser;
      if (user != null) {
        final profile = await _supabase
            .from('profiles')
            .select('role')
            .eq('id', user.id)
            .maybeSingle();

        if (mounted) {
          _role = (profile?['role']?.toString() ?? 'padre').trim().toLowerCase();
        }
      }

      final results = await Future.wait<dynamic>([
        _supabase
            .from('profiles')
            .select('id, full_name')
            .eq('role', 'maestra'),
        _supabase
            .from('classrooms')
            .select('*, profiles(full_name)')
            .order('id'),
        _supabase
            .from('students')
            .select('*, classrooms(name)')
            .order('created_at', ascending: false),
        _supabase
            .from('student_parents')
            .select('student_id, parent_id, profiles(id, full_name, phone, dni)'),
        _supabase
            .from('profiles')
            .select('*')
            .eq('role', 'padre')
            .order('full_name'),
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
          _teachers = List.from(results[0]);
          _classrooms = List.from(results[1]);
          _students = List.from(results[2]);
          _parentByStudentId = parentMap;
          _parents = List.from(results[4]);
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudieron cargar los datos de matrícula.')),
            backgroundColor: RecreaTheme.rosa,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _toggleDocsVerified(String studentId, bool currentValue) async {
    setState(() => _updatingStudentId = studentId);
    try {
      await _supabase
          .from('students')
          .update({'docs_verified': !currentValue})
          .eq('id', studentId);

      if (mounted) {
        setState(() {
          final index = _students.indexWhere((s) => s['id'] == studentId);
          if (index != -1) {
            _students[index]['docs_verified'] = !currentValue;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo actualizar el estado del alumno.')),
            backgroundColor: RecreaTheme.rosa,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _updatingStudentId = null);
      }
    }
  }

  Future<void> _sendMissingDocsWhatsApp(Map<String, dynamic> student) async {
    final stId = student['id']?.toString() ?? '';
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

    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9]'), '');
    final fullPhone = cleanPhone.startsWith('51') ? cleanPhone : '51$cleanPhone';
    final parentName = parent?['full_name']?.toString() ?? 'Familia Recrea';
    final stName = '${student['first_names'] ?? ''} ${student['last_names'] ?? ''}'.trim();

    final msg = Uri.encodeComponent(
      'Hola $parentName, le saludamos de RECREA. Le recordamos completar o actualizar los documentos de matrícula de $stName (Foto y DNI) en la app RECREA para finalizar su verificación.',
    );
    final uri = Uri.parse('https://wa.me/$fullPhone?text=$msg');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _showStudentDocsDialog(Map<String, dynamic> student) {
    String? photoUrl = student['photo_url']?.toString();
    String? childDniUrl = student['child_dni_url']?.toString();
    String? parentDniUrl = student['parent_dni_url']?.toString();
    final driveUrl = student['drive_docs_url']?.toString();
    final stId = student['id']?.toString() ?? '';
    final bool isVerified = student['docs_verified'] == true;
    final bool hasParentPhone =
        (_parentByStudentId[stId]?['phone']?.toString().isNotEmpty ?? false);
    String? uploadingField;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> uploadDoc(String columnKey, bool isImageOnly) async {
            setDialogState(() => uploadingField = columnKey);
            try {
              final uploaded = isImageOnly
                  ? await CloudinaryService.pickAndUploadImage()
                  : await CloudinaryService.pickAndUploadDocument();
              if (uploaded == null || uploaded.isEmpty) return;

              await _supabase
                  .from('students')
                  .update({columnKey: uploaded})
                  .eq('id', stId);

              if (ctx.mounted) {
                setDialogState(() {
                  if (columnKey == 'photo_url') photoUrl = uploaded;
                  if (columnKey == 'child_dni_url') childDniUrl = uploaded;
                  if (columnKey == 'parent_dni_url') parentDniUrl = uploaded;
                });
              }
              await _loadInitialData();
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ErrorTranslator.translate(
                        e,
                        fallback: 'No se pudo subir el documento.',
                      ),
                    ),
                    backgroundColor: RecreaTheme.rosa,
                  ),
                );
              }
            } finally {
              if (ctx.mounted) setDialogState(() => uploadingField = null);
            }
          }

          return AlertDialog(
            backgroundColor: RecreaTheme.blanco,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: Text(
              'Documentos de ${student['first_names']}',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: RecreaTheme.oscuro,
              ),
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (photoUrl != null && photoUrl!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: InkWell(
                          onTap: () => MediaPreviewDialog.show(
                            context,
                            title: 'Foto de ${student['first_names']}',
                            url: photoUrl!,
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: Image.network(
                              photoUrl!,
                              height: 120,
                              width: 120,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ),
                    _buildAdminDocTile(
                      'Foto del Niño(a)',
                      photoUrl,
                      Icons.face_retouching_natural_rounded,
                      isUploading: uploadingField == 'photo_url',
                      onUpload: _role == 'admin'
                          ? () => uploadDoc('photo_url', true)
                          : null,
                    ),
                    const SizedBox(height: 10),
                    _buildAdminDocTile(
                      'DNI del Niño(a) (PDF / Img)',
                      childDniUrl,
                      Icons.badge_rounded,
                      isUploading: uploadingField == 'child_dni_url',
                      onUpload: _role == 'admin'
                          ? () => uploadDoc('child_dni_url', false)
                          : null,
                    ),
                    const SizedBox(height: 10),
                    _buildAdminDocTile(
                      'DNI del Apoderado (PDF / Img)',
                      parentDniUrl,
                      Icons.assignment_ind_rounded,
                      isUploading: uploadingField == 'parent_dni_url',
                      onUpload: _role == 'admin'
                          ? () => uploadDoc('parent_dni_url', false)
                          : null,
                    ),
                    if (driveUrl != null && driveUrl.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _buildAdminDocTile(
                        'Carpeta Drive (Antiguo)',
                        driveUrl,
                        Icons.add_to_drive_rounded,
                      ),
                    ],
                    if (!isVerified && hasParentPhone) ...[
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: RecreaTheme.turquesa,
                            side: const BorderSide(color: RecreaTheme.turquesa),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _sendMissingDocsWhatsApp(student);
                          },
                          icon: const Icon(Icons.chat_rounded, size: 18),
                          label: const Text(
                            'Solicitar documentos por WhatsApp',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text(
                  'Cerrar',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: RecreaTheme.textoMudo,
                  ),
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isVerified
                      ? RecreaTheme.amarillo
                      : RecreaTheme.verde,
                  foregroundColor: RecreaTheme.blanco,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _toggleDocsVerified(stId, isVerified);
                },
                icon: Icon(
                  isVerified
                      ? Icons.pending_actions_rounded
                      : Icons.verified_rounded,
                  size: 18,
                ),
                label: Text(
                  isVerified ? 'Marcar Pendiente' : 'Validar Documentos',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildAdminDocTile(
    String label,
    String? url,
    IconData icon, {
    bool isUploading = false,
    VoidCallback? onUpload,
  }) {
    final hasFile = url != null && url.isNotEmpty;
    return ListTile(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: hasFile
              ? RecreaTheme.turquesa.withValues(alpha: 0.4)
              : RecreaTheme.bordeClaro,
        ),
      ),
      tileColor: hasFile ? RecreaTheme.turquesaSuave : RecreaTheme.fondoBase,
      leading: Icon(
        icon,
        color: hasFile ? RecreaTheme.turquesa : RecreaTheme.textoMudo,
      ),
      title: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
      subtitle: Text(
        hasFile ? 'Subido • Toca para previsualizar' : 'Pendiente de subir',
        style: TextStyle(
          fontSize: 11,
          color: hasFile ? RecreaTheme.turquesa : RecreaTheme.textoMudo,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasFile)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(
                Icons.zoom_in_rounded,
                size: 18,
                color: RecreaTheme.turquesa,
              ),
            ),
          if (onUpload != null)
            IconButton(
              tooltip: hasFile ? 'Reemplazar archivo' : 'Subir desde Secretaría',
              onPressed: isUploading ? null : onUpload,
              icon: isUploading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: RecreaTheme.turquesa,
                      ),
                    )
                  : Icon(
                      hasFile
                          ? Icons.upload_file_rounded
                          : Icons.cloud_upload_rounded,
                      size: 20,
                      color: RecreaTheme.turquesa,
                    ),
            ),
        ],
      ),
      onTap: hasFile
          ? () => MediaPreviewDialog.show(context, title: label, url: url)
          : onUpload,
    );
  }

  Future<void> _showCreateClassroomDialog() async {
    final nameCtrl = TextEditingController();
    String selectedType = 'regular';
    String? selectedTeacherId = _teachers.isNotEmpty
        ? _teachers.first['id'] as String
        : null;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'Crear Nueva Aula',
            style: TextStyle(
              color: RecreaTheme.oscuro,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nombre (Ej: 3 Años - Ositos)',
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: selectedType,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Modalidad / Turno',
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'regular',
                    child: Text(
                      'Regular (Turno Mañana)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'terapia',
                    child: Text(
                      'Terapia (Tarde)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: (val) => setDialogState(() => selectedType = val!),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String?>(
                value: selectedTeacherId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Maestra Asignada',
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      'Sin asignar aún',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ..._teachers.map(
                    (t) => DropdownMenuItem<String?>(
                      value: t['id'] as String,
                      child: Text(
                        t['full_name'] as String,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (val) =>
                    setDialogState(() => selectedTeacherId = val),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text(
                'Cancelar',
                style: TextStyle(color: RecreaTheme.textoMudo),
              ),
            ),
            ElevatedButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                try {
                  await _supabase.from('classrooms').insert({
                    'name': nameCtrl.text.trim(),
                    'type': selectedType,
                    'teacher_id': selectedTeacherId,
                  });
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _loadInitialData();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ErrorTranslator.translate(
                            e,
                            fallback: 'No se pudo crear el aula.',
                          ),
                        ),
                        backgroundColor: RecreaTheme.rosa,
                      ),
                    );
                  }
                }
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateStudentDialog() async {
    if (_classrooms.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Crea un Aula primero.'),
          backgroundColor: RecreaTheme.amarillo,
        ),
      );
      _tabController.animateTo(1);
      return;
    }

    // 1. Apoderado (Vincular existente o crear cuenta nueva al instante)
    String parentMode = _parents.isEmpty ? 'new' : 'existing';
    String? selectedParentId;
    final parentNameCtrl = TextEditingController();
    final parentDniCtrl = TextEditingController();
    final parentPhoneCtrl = TextEditingController();
    final parentEmailCtrl = TextEditingController();
    final parentPwCtrl = TextEditingController();

    // 2. Datos del Alumno
    int selectedClassroomId = _classrooms.first['id'] as int;
    String selectedType = _classrooms.first['type'] as String;
    final firstNamesCtrl = TextEditingController();
    final lastNamesCtrl = TextEditingController();
    final dniCtrl = TextEditingController();
    final allergiesCtrl = TextEditingController();

    // 3. Contacto de Emergencia (Opcional)
    final emgNameCtrl = TextEditingController();
    final emgRelCtrl = TextEditingController();
    final emgPhoneCtrl = TextEditingController();

    // 4. Documentos y Verificación
    String? uploadedPhotoUrl;
    String? uploadedChildDniUrl;
    String? uploadedParentDniUrl;
    String? uploadingKey;
    bool docsVerifiedNow = true;

    // 5. Pago de Matrícula
    const List<String> paymentConcepts = [
      'Matrícula 2026',
      'Matrícula + Pensión Marzo',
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
      'Terapia / Taller Extra',
      'Materiales / Otros',
    ];
    bool markPaymentPaid = true;
    String selectedConcept = 'Matrícula 2026';
    final amountCtrl = TextEditingController(text: '250.00');
    String paymentMethod = 'Efectivo en Secretaría';
    final opNumberCtrl = TextEditingController(text: 'PRESENCIAL');
    String? uploadedVoucherUrl;

    bool isSubmitting = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> handleUpload(String key, bool isImageOnly) async {
            setDialogState(() => uploadingKey = key);
            try {
              final url = isImageOnly
                  ? await CloudinaryService.pickAndUploadImage()
                  : await CloudinaryService.pickAndUploadDocument();
              if (url != null && url.isNotEmpty && ctx.mounted) {
                setDialogState(() {
                  if (key == 'photo') uploadedPhotoUrl = url;
                  if (key == 'child_dni') uploadedChildDniUrl = url;
                  if (key == 'parent_dni') uploadedParentDniUrl = url;
                  if (key == 'voucher') uploadedVoucherUrl = url;
                });
              }
            } finally {
              if (ctx.mounted) setDialogState(() => uploadingKey = null);
            }
          }

          return AlertDialog(
            backgroundColor: RecreaTheme.blanco,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Row(
              children: [
                Icon(Icons.how_to_reg_rounded, color: RecreaTheme.turquesa),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Matrícula Presencial / Secretaría',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                      color: RecreaTheme.oscuro,
                    ),
                  ),
                ),
              ],
            ),
            content: Container(
              width: double.maxFinite,
              constraints: const BoxConstraints(maxWidth: 560),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // SECCIÓN 1: APODERADO
                    const Text(
                      '1. APODERADO Y ACCESO A LA APP',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: RecreaTheme.turquesa,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Vincular Padre Existente'),
                          selected: parentMode == 'existing',
                          selectedColor: RecreaTheme.turquesaSuave,
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: parentMode == 'existing'
                                ? RecreaTheme.turquesa
                                : RecreaTheme.textoMudo,
                          ),
                          onSelected: (_) =>
                              setDialogState(() => parentMode = 'existing'),
                        ),
                        ChoiceChip(
                          label: const Text('+ Crear Cuenta Nueva Ahora'),
                          selected: parentMode == 'new',
                          selectedColor: RecreaTheme.verdeSuave,
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: parentMode == 'new'
                                ? RecreaTheme.verde
                                : RecreaTheme.textoMudo,
                          ),
                          onSelected: (_) =>
                              setDialogState(() => parentMode = 'new'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (parentMode == 'existing')
                      SearchablePickerField(
                        label: 'Buscar Padre / Apoderado (Opcional)',
                        hintText: 'Escribe nombre, apellido o DNI...',
                        icon: Icons.person_search_rounded,
                        items: _parents.map((p) {
                          final pName =
                              p['full_name']?.toString() ?? 'Apoderado';
                          final pDni = p['dni']?.toString() ?? '';
                          final pPhone = p['phone']?.toString() ?? '';
                          final sub = [
                            if (pDni.isNotEmpty) 'DNI: $pDni',
                            if (pPhone.isNotEmpty) 'Cel: $pPhone',
                          ].join(' • ');
                          return SearchablePickerItem(
                            id: p['id'].toString(),
                            title: pName,
                            subtitle: sub.isEmpty ? null : sub,
                            searchText: '$pName $pDni $pPhone',
                          );
                        }).toList(),
                        selectedId: selectedParentId,
                        onSelected: (val) =>
                            setDialogState(() => selectedParentId = val),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: RecreaTheme.fondoBase,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: RecreaTheme.bordeClaro),
                        ),
                        child: Column(
                          children: [
                            TextField(
                              controller: parentNameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Nombre y Apellidos del Padre/Madre',
                                prefixIcon: Icon(Icons.person_outline_rounded),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: parentDniCtrl,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(8),
                                    ],
                                    decoration: const InputDecoration(
                                      labelText: 'DNI Apoderado',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: parentPhoneCtrl,
                                    keyboardType: TextInputType.phone,
                                    decoration: const InputDecoration(
                                      labelText: 'Celular / WhatsApp',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: parentEmailCtrl,
                              keyboardType: TextInputType.emailAddress,
                              decoration: const InputDecoration(
                                labelText: 'Correo de Acceso (ej: usuario@recrea.com)',
                                prefixIcon: Icon(Icons.mail_outline_rounded),
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: parentPwCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Contraseña (mín. 6 caracteres)',
                                prefixIcon: Icon(Icons.key_rounded),
                              ),
                            ),
                          ],
                        ),
                      ),

                    const SizedBox(height: 20),
                    // SECCIÓN 2: ALUMNO
                    const Text(
                      '2. DATOS DEL ALUMNO(A)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: RecreaTheme.rosa,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      value: selectedClassroomId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Aula / Salón Asignado',
                      ),
                      items: _classrooms
                          .map(
                            (c) => DropdownMenuItem<int>(
                              value: c['id'] as int,
                              child: Text(
                                '${c['name']} (${c['type'] == 'regular' ? 'Mañana' : 'Tarde'})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        final room = _classrooms.firstWhere(
                          (c) => c['id'] == val,
                        );
                        setDialogState(() {
                          selectedClassroomId = val!;
                          selectedType = room['type'] as String;
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: firstNamesCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nombres del Niño(a)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: lastNamesCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Apellidos',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: dniCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(8),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'DNI Niño(a) (8 dígitos)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: allergiesCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Alergias / Condición (Opc.)',
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),
                    // SECCIÓN 3: EMERGENCIA
                    const Text(
                      '3. CONTACTO DE EMERGENCIA / RECOJO (OPCIONAL)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: RecreaTheme.amarillo,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: emgNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre Persona Autorizada',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: emgRelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Parentesco (Ej: Abuela)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: emgPhoneCtrl,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(
                              labelText: 'Teléfono Emergencia',
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),
                    // SECCIÓN 4: DOCUMENTOS
                    const Text(
                      '4. DOCUMENTOS Y REQUISITOS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: RecreaTheme.turquesa,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: uploadingKey != null
                              ? null
                              : () => handleUpload('photo', true),
                          icon: Icon(
                            uploadedPhotoUrl != null
                                ? Icons.check_circle_rounded
                                : Icons.camera_alt_outlined,
                            size: 16,
                            color: uploadedPhotoUrl != null
                                ? RecreaTheme.verde
                                : RecreaTheme.turquesa,
                          ),
                          label: Text(
                            uploadingKey == 'photo'
                                ? 'Subiendo...'
                                : (uploadedPhotoUrl != null
                                      ? 'Foto Lista'
                                      : 'Foto Niño'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: uploadingKey != null
                              ? null
                              : () => handleUpload('child_dni', false),
                          icon: Icon(
                            uploadedChildDniUrl != null
                                ? Icons.check_circle_rounded
                                : Icons.badge_outlined,
                            size: 16,
                            color: uploadedChildDniUrl != null
                                ? RecreaTheme.verde
                                : RecreaTheme.turquesa,
                          ),
                          label: Text(
                            uploadingKey == 'child_dni'
                                ? 'Subiendo...'
                                : (uploadedChildDniUrl != null
                                      ? 'DNI Niño Listo'
                                      : 'DNI Niño'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: uploadingKey != null
                              ? null
                              : () => handleUpload('parent_dni', false),
                          icon: Icon(
                            uploadedParentDniUrl != null
                                ? Icons.check_circle_rounded
                                : Icons.assignment_ind_outlined,
                            size: 16,
                            color: uploadedParentDniUrl != null
                                ? RecreaTheme.verde
                                : RecreaTheme.turquesa,
                          ),
                          label: Text(
                            uploadingKey == 'parent_dni'
                                ? 'Subiendo...'
                                : (uploadedParentDniUrl != null
                                      ? 'DNI Padre Listo'
                                      : 'DNI Padre'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      activeColor: RecreaTheme.verde,
                      title: const Text(
                        'Documentos revisados y conformes (Docs OK)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: const Text(
                        'Desmárcalo si el padre subirá sus fotos después desde casa.',
                        style: TextStyle(fontSize: 11),
                      ),
                      value: docsVerifiedNow,
                      onChanged: (v) =>
                          setDialogState(() => docsVerifiedNow = v),
                    ),

                    const Divider(height: 24),
                    // SECCIÓN 5: PAGO DE MATRÍCULA
                    const Text(
                      '5. PAGO DE MATRÍCULA (TESORERÍA)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: RecreaTheme.verde,
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      activeColor: RecreaTheme.verde,
                      title: Text(
                        markPaymentPaid
                            ? 'Pago cobrado en Secretaría (Aprobado)'
                            : 'Dejar pago como PENDIENTE en la App',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        markPaymentPaid
                            ? 'Desbloquea todas las secciones del padre de inmediato.'
                            : 'El padre deberá adjuntar su voucher para desbloquear su app.',
                        style: const TextStyle(fontSize: 11),
                      ),
                      value: markPaymentPaid,
                      onChanged: (v) =>
                          setDialogState(() => markPaymentPaid = v),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: selectedConcept,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Concepto de Pago',
                            ),
                            items: paymentConcepts
                                .map(
                                  (c) => DropdownMenuItem<String>(
                                    value: c,
                                    child: Text(
                                      c,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (val) => setDialogState(
                              () => selectedConcept = val ?? 'Matrícula 2026',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Monto S/',
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (markPaymentPaid) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: paymentMethod,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Medio de Pago',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Efectivo en Secretaría',
                                  child: Text(
                                    'Efectivo en Secretaría',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Yape / Plin',
                                  child: Text(
                                    'Yape / Plin',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Transferencia BCP',
                                  child: Text(
                                    'Transferencia BCP',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Transferencia Interbank',
                                  child: Text(
                                    'Transferencia Interbank',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'POS / Tarjeta',
                                  child: Text(
                                    'POS / Tarjeta',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                              onChanged: (val) => setDialogState(
                                () => paymentMethod = val!,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: opNumberCtrl,
                              decoration: const InputDecoration(
                                labelText: 'N° Operación / Recibo',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: uploadingKey != null
                            ? null
                            : () => handleUpload('voucher', true),
                        icon: Icon(
                          uploadedVoucherUrl != null
                              ? Icons.check_circle_rounded
                              : Icons.receipt_long_rounded,
                          size: 16,
                          color: uploadedVoucherUrl != null
                              ? RecreaTheme.verde
                              : RecreaTheme.turquesa,
                        ),
                        label: Text(
                          uploadingKey == 'voucher'
                              ? 'Subiendo voucher...'
                              : (uploadedVoucherUrl != null
                                    ? 'Voucher Adjuntado'
                                    : 'Adjuntar Foto de Voucher (Opcional)'),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.of(ctx).pop(),
                child: const Text(
                  'Cancelar',
                  style: TextStyle(color: RecreaTheme.textoMudo),
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: RecreaTheme.turquesa,
                  foregroundColor: RecreaTheme.blanco,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: isSubmitting || uploadingKey != null
                    ? null
                    : () async {
                        final stFirst = firstNamesCtrl.text.trim();
                        final stLast = lastNamesCtrl.text.trim();
                        final stDni = dniCtrl.text.trim();
                        final parsedAmount =
                            double.tryParse(amountCtrl.text.trim()) ?? 0;

                        if (stFirst.isEmpty ||
                            stLast.isEmpty ||
                            stDni.length != 8) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Completa los nombres, apellidos y DNI (8 dígitos) del alumno.',
                              ),
                              backgroundColor: RecreaTheme.amarillo,
                            ),
                          );
                          return;
                        }

                        if (parsedAmount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Ingresa un monto de matrícula válido.',
                              ),
                              backgroundColor: RecreaTheme.amarillo,
                            ),
                          );
                          return;
                        }

                        String? finalParentId = selectedParentId;
                        String? whatsappPhone;
                        String? whatsappName;
                        String? createdEmail;
                        String? createdPw;

                        if (parentMode == 'new') {
                          final pName = parentNameCtrl.text.trim();
                          final pPhone = parentPhoneCtrl.text.trim();
                          final pEmail =
                              parentEmailCtrl.text.trim().toLowerCase();
                          final pPw = parentPwCtrl.text.trim();

                          if (pName.isEmpty ||
                              !pEmail.contains('@') ||
                              pPw.length < 6) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Para crear la cuenta del padre ingresa nombre, correo válido y clave de mín. 6 caracteres.',
                                ),
                                backgroundColor: RecreaTheme.amarillo,
                              ),
                            );
                            return;
                          }
                          whatsappPhone = pPhone;
                          whatsappName = pName;
                          createdEmail = pEmail;
                          createdPw = pPw;
                        } else if (selectedParentId != null) {
                          final found = _parents.cast<Map>().firstWhere(
                            (p) => p['id']?.toString() == selectedParentId,
                            orElse: () => {},
                          );
                          whatsappPhone = found['phone']?.toString();
                          whatsappName = found['full_name']?.toString();
                        }

                        setDialogState(() => isSubmitting = true);
                        try {
                          // Paso A: Crear cuenta del padre si eligió "Crear Cuenta Nueva"
                          if (parentMode == 'new') {
                            final rpcRes = await _supabase.rpc(
                              'admin_create_user_account',
                              params: {
                                'p_email': createdEmail,
                                'p_password': createdPw,
                                'p_full_name': whatsappName,
                                'p_dni': parentDniCtrl.text.trim(),
                                'p_phone': whatsappPhone ?? '',
                                'p_role': 'padre',
                              },
                            );
                            finalParentId = rpcRes?.toString();

                            if (finalParentId != null &&
                                finalParentId.isNotEmpty) {
                              final meta =
                                  _supabase.auth.currentUser?.userMetadata ??
                                      {};
                              final pwVault = Map<String, dynamic>.from(
                                meta['credentials_vault'] is Map
                                    ? meta['credentials_vault'] as Map
                                    : {},
                              );
                              final emVault = Map<String, dynamic>.from(
                                meta['emails_vault'] is Map
                                    ? meta['emails_vault'] as Map
                                    : {},
                              );
                              pwVault[finalParentId] = createdPw;
                              emVault[finalParentId] = createdEmail;
                              await _supabase.auth.updateUser(
                                UserAttributes(
                                  data: {
                                    'credentials_vault': pwVault,
                                    'emails_vault': emVault,
                                  },
                                ),
                              );
                            }
                          }

                          // Paso B: Insertar Alumno
                          final studentResponse = await _supabase
                              .from('students')
                              .insert({
                                'classroom_id': selectedClassroomId,
                                'first_names': stFirst,
                                'last_names': stLast,
                                'dni': stDni,
                                'allergies': allergiesCtrl.text.trim().isEmpty
                                    ? 'Ninguna'
                                    : allergiesCtrl.text.trim(),
                                'type': selectedType,
                                'photo_url': uploadedPhotoUrl,
                                'child_dni_url': uploadedChildDniUrl,
                                'parent_dni_url': uploadedParentDniUrl,
                                'qr_code_string': 'RECREA-$stDni',
                                'docs_verified': docsVerifiedNow,
                              })
                              .select()
                              .single();

                          final String newStudentId =
                              studentResponse['id'].toString();

                          // Paso C: Vincular Alumno <-> Padre en student_parents
                          if (finalParentId != null &&
                              finalParentId.isNotEmpty) {
                            await _supabase.from('student_parents').insert({
                              'student_id': newStudentId,
                              'parent_id': finalParentId,
                            });
                          }

                          // Paso D: Insertar Contacto de Emergencia si se llenó
                          if (emgNameCtrl.text.trim().isNotEmpty) {
                            await _supabase.from('emergency_pickups').insert({
                              'student_id': newStudentId,
                              'full_name': emgNameCtrl.text.trim(),
                              'relationship': emgRelCtrl.text.trim().isEmpty
                                  ? 'Familiar'
                                  : emgRelCtrl.text.trim(),
                              'phone': emgPhoneCtrl.text.trim(),
                            });
                          }

                          // Paso E: Registrar Pago de Matrícula (PAGADO o PENDIENTE)
                          await _supabase.from('payments').insert({
                            'student_id': newStudentId,
                            'concept': selectedConcept,
                            'amount': parsedAmount,
                            'payment_method': markPaymentPaid
                                ? paymentMethod
                                : null,
                            'operation_number': markPaymentPaid
                                ? (opNumberCtrl.text.trim().isEmpty
                                      ? 'PRESENCIAL'
                                      : opNumberCtrl.text.trim())
                                : null,
                            'voucher_url': uploadedVoucherUrl,
                            'status': markPaymentPaid ? 'PAGADO' : 'PENDIENTE',
                            'validated_at': markPaymentPaid
                                ? DateTime.now().toUtc().toIso8601String()
                                : null,
                          });

                          if (ctx.mounted) Navigator.of(ctx).pop();
                          await _loadInitialData();

                          if (mounted) {
                            final cleanPhone =
                                (whatsappPhone ?? '').replaceAll(
                              RegExp(r'[^0-9]'),
                              '',
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                duration: const Duration(seconds: 6),
                                content: Text(
                                  '¡Matrícula de $stFirst registrada con éxito!',
                                ),
                                backgroundColor: RecreaTheme.verde,
                                action: cleanPhone.isNotEmpty
                                    ? SnackBarAction(
                                        label: 'Enviar WhatsApp',
                                        textColor: Colors.white,
                                        onPressed: () async {
                                          final fullPhone =
                                              cleanPhone.startsWith('51')
                                                  ? cleanPhone
                                                  : '51$cleanPhone';
                                          final credLine = (createdEmail !=
                                                      null &&
                                                  createdPw != null)
                                              ? '\n\nTus accesos a la Intranet RECREA:\n• Correo: $createdEmail\n• Clave: $createdPw'
                                              : '';
                                          final msg =
                                              'Hola ${whatsappName ?? 'Familia Recrea'}, confirmamos la matrícula de $stFirst $stLast en RECREA.$credLine\n\n¡Bienvenidos!';
                                          final uri = Uri.parse(
                                            'https://wa.me/$fullPhone?text=${Uri.encodeComponent(msg)}',
                                          );
                                          if (await canLaunchUrl(uri)) {
                                            await launchUrl(
                                              uri,
                                              mode: LaunchMode
                                                  .externalApplication,
                                            );
                                          }
                                        },
                                      )
                                    : null,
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
                                    fallback:
                                        'No se pudo completar la matrícula. Verifica los datos.',
                                  ),
                                ),
                                backgroundColor: RecreaTheme.rosa,
                              ),
                            );
                          }
                        } finally {
                          if (ctx.mounted) {
                            setDialogState(() => isSubmitting = false);
                          }
                        }
                      },
                icon: isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.check_circle_outline_rounded, size: 18),
                label: Text(
                  isSubmitting ? 'Registrando...' : 'Completar Matrícula',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showEditStudentDialog(Map<String, dynamic> student) async {
    final String stId = student['id'].toString();
    final firstNamesCtrl = TextEditingController(
      text: student['first_names']?.toString() ?? '',
    );
    final lastNamesCtrl = TextEditingController(
      text: student['last_names']?.toString() ?? '',
    );
    final dniCtrl = TextEditingController(
      text: student['dni']?.toString() ?? '',
    );
    final allergiesCtrl = TextEditingController(
      text: student['allergies']?.toString() ?? '',
    );

    int selectedClassroomId =
        student['classroom_id'] as int? ?? (_classrooms.first['id'] as int);
    String selectedType =
        student['type']?.toString() ??
        (_classrooms.first['type']?.toString() ?? 'regular');
    String? selectedParentId = _parentByStudentId[stId]?['id']?.toString();
    if (selectedParentId != null &&
        !_parents.any((p) => p['id']?.toString() == selectedParentId)) {
      selectedParentId = null;
    }

    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'Editar Ficha del Alumno',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: RecreaTheme.oscuro,
            ),
          ),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    value: selectedClassroomId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Aula / Salón Asignado',
                    ),
                    items: _classrooms
                        .map(
                          (c) => DropdownMenuItem<int>(
                            value: c['id'] as int,
                            child: Text(
                              '${c['name']} (${c['type'] == 'regular' ? 'Mañana' : 'Tarde'})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      final room = _classrooms.firstWhere(
                        (c) => c['id'] == val,
                      );
                      setDialogState(() {
                        selectedClassroomId = val!;
                        selectedType = room['type'] as String;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  SearchablePickerField(
                    label: 'Apoderado Vinculado (Cuenta Padre)',
                    hintText: 'Buscar padre por nombre o DNI...',
                    icon: Icons.family_restroom_rounded,
                    items: _parents.map((p) {
                      final pName = p['full_name']?.toString() ?? 'Apoderado';
                      final pDni = p['dni']?.toString() ?? '';
                      final pPhone = p['phone']?.toString() ?? '';
                      final sub = [
                        if (pDni.isNotEmpty) 'DNI: $pDni',
                        if (pPhone.isNotEmpty) 'Cel: $pPhone',
                      ].join(' • ');
                      return SearchablePickerItem(
                        id: p['id'].toString(),
                        title: pName,
                        subtitle: sub.isEmpty ? null : sub,
                        searchText: '$pName $pDni $pPhone',
                      );
                    }).toList(),
                    selectedId: selectedParentId,
                    onSelected: (val) =>
                        setDialogState(() => selectedParentId = val),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: firstNamesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nombres del Niño(a)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: lastNamesCtrl,
                    decoration: const InputDecoration(labelText: 'Apellidos'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: dniCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(8),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'DNI (8 dígitos)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: allergiesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Alergias / Notas Médicas',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
              child: const Text(
                'Cancelar',
                style: TextStyle(color: RecreaTheme.textoMudo),
              ),
            ),
            ElevatedButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      final fName = firstNamesCtrl.text.trim();
                      final lName = lastNamesCtrl.text.trim();
                      final dni = dniCtrl.text.trim();
                      if (fName.isEmpty || lName.isEmpty || dni.length != 8) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Verifica los nombres, apellidos y DNI (8 dígitos).',
                            ),
                            backgroundColor: RecreaTheme.amarillo,
                          ),
                        );
                        return;
                      }
                      setDialogState(() => isSaving = true);
                      try {
                        await _supabase.from('students').update({
                          'classroom_id': selectedClassroomId,
                          'type': selectedType,
                          'first_names': fName,
                          'last_names': lName,
                          'dni': dni,
                          'qr_code_string': 'RECREA-$dni',
                          'allergies': allergiesCtrl.text.trim().isEmpty
                              ? 'Ninguna'
                              : allergiesCtrl.text.trim(),
                        }).eq('id', stId);

                        await _supabase
                            .from('student_parents')
                            .delete()
                            .eq('student_id', stId);
                        if (selectedParentId != null &&
                            selectedParentId!.isNotEmpty) {
                          await _supabase.from('student_parents').insert({
                            'student_id': stId,
                            'parent_id': selectedParentId,
                          });
                        }

                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _loadInitialData();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Datos del alumno actualizados.'),
                              backgroundColor: RecreaTheme.verde,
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
                                  fallback:
                                      'No se pudieron actualizar los datos del alumno.',
                                ),
                              ),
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

  Future<void> _confirmDeleteStudent(Map<String, dynamic> student) async {
    final String stId = student['id'].toString();
    final String stName =
        '${student['first_names'] ?? ''} ${student['last_names'] ?? ''}'.trim();
    bool isDeleting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            '¿Eliminar Alumno?',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: RecreaTheme.rosa,
            ),
          ),
          content: Text(
            'Se eliminará la matrícula de $stName junto con su historial de pagos, asistencia y útiles asociados. Esta acción no se puede deshacer.',
            style: const TextStyle(color: RecreaTheme.oscuro, fontSize: 13.5),
          ),
          actions: [
            TextButton(
              onPressed: isDeleting ? null : () => Navigator.of(ctx).pop(),
              child: const Text(
                'Cancelar',
                style: TextStyle(color: RecreaTheme.textoMudo),
              ),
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
                        await Future.wait([
                          _supabase
                              .from('student_parents')
                              .delete()
                              .eq('student_id', stId),
                          _supabase
                              .from('emergency_pickups')
                              .delete()
                              .eq('student_id', stId),
                          _supabase
                              .from('student_supplies')
                              .delete()
                              .eq('student_id', stId),
                          _supabase
                              .from('attendance')
                              .delete()
                              .eq('student_id', stId),
                          _supabase
                              .from('payments')
                              .delete()
                              .eq('student_id', stId),
                          _supabase
                              .from('agenda_entries')
                              .delete()
                              .eq('student_id', stId),
                        ]);
                        await _supabase
                            .from('students')
                            .delete()
                            .eq('id', stId);

                        _selectedStudentIdsForPrint.remove(stId);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _loadInitialData();

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Alumno $stName eliminado.'),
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
                                  fallback: 'No se pudo eliminar el alumno.',
                                ),
                              ),
                              backgroundColor: RecreaTheme.rosa,
                            ),
                          );
                        }
                      } finally {
                        if (ctx.mounted) {
                          setDialogState(() => isDeleting = false);
                        }
                      }
                    },
              icon: const Icon(Icons.delete_forever_rounded, size: 18),
              label: Text(isDeleting ? 'Eliminando...' : 'Sí, Eliminar'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: RecreaTheme.fondoBase,
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: RecreaTheme.turquesa),
            )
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
                  toolbarHeight: 0,
                  bottom: TabBar(
                    controller: _tabController,
                    indicatorColor: RecreaTheme.turquesa,
                    indicatorWeight: 3,
                    labelColor: RecreaTheme.turquesa,
                    unselectedLabelColor: RecreaTheme.textoMudo,
                    labelStyle: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                    tabs: const [
                      Tab(
                        height: 44,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.child_care_rounded, size: 18),
                            SizedBox(width: 6),
                            Text('Alumnos'),
                          ],
                        ),
                      ),
                      Tab(
                        height: 44,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.meeting_room_rounded, size: 18),
                            SizedBox(width: 6),
                            Text('Aulas'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              body: TabBarView(
                controller: _tabController,
                children: [_buildStudentsGrid(), _buildClassroomsGrid()],
              ),
            ),
      floatingActionButton: _role == 'admin'
          ? AutoCollapseFab(
              label: 'Nuevo Registro',
              onPressed: () {
                if (_tabController.index == 0) {
                  _showCreateStudentDialog();
                } else {
                  _showCreateClassroomDialog();
                }
              },
            )
          : null,
    );
  }

  Widget _buildStudentsGrid() {
    final isMobileStudent = MediaQuery.of(context).size.width < 500;
    if (_students.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.child_care_rounded,
              size: 80,
              color: RecreaTheme.bordeClaro,
            ),
            SizedBox(height: 16),
            Text(
              'No hay alumnos matriculados aún.',
              style: TextStyle(
                color: RecreaTheme.textoMudo,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    List filteredStudents = _showOnlyMissingDocs
        ? _students
            .where((s) => (s['docs_verified'] as bool? ?? false) == false)
            .toList()
        : List.from(_students);

    filteredStudents.sort((a, b) {
      final nameA = '${a['first_names']} ${a['last_names']}'.toLowerCase();
      final nameB = '${b['first_names']} ${b['last_names']}'.toLowerCase();
      return nameA.compareTo(nameB);
    });

    final bool allFilteredSelected = filteredStudents.isNotEmpty &&
        filteredStudents.every(
          (s) => _selectedStudentIdsForPrint.contains(s['id'].toString()),
        );

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${filteredStudents.length} alumnos',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: RecreaTheme.textoMudo,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: () {
                        setState(() {
                          if (allFilteredSelected) {
                            _selectedStudentIdsForPrint.clear();
                          } else {
                            for (var s in filteredStudents) {
                              _selectedStudentIdsForPrint.add(
                                s['id'].toString(),
                              );
                            }
                          }
                        });
                      },
                      icon: Icon(
                        allFilteredSelected
                            ? Icons.deselect_rounded
                            : Icons.select_all_rounded,
                        size: 18,
                        color: RecreaTheme.turquesa,
                      ),
                      label: Text(
                        allFilteredSelected ? 'Ninguno' : 'Todos',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: RecreaTheme.turquesa,
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_selectedStudentIdsForPrint.isNotEmpty) ...[
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: RecreaTheme.turquesa,
                          foregroundColor: RecreaTheme.blanco,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.print_rounded, size: 16),
                        label: Text(
                          'Carnets (${_selectedStudentIdsForPrint.length})',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: _printSelectedCarnets,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _showOnlyMissingDocs
                            ? RecreaTheme.amarilloSuave
                            : RecreaTheme.blanco,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _showOnlyMissingDocs
                              ? RecreaTheme.amarillo.withValues(alpha: 0.3)
                              : RecreaTheme.bordeClaro,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Faltan Docs',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: _showOnlyMissingDocs
                                  ? RecreaTheme.amarillo
                                  : RecreaTheme.textoMudo,
                            ),
                          ),
                          const SizedBox(width: 4),
                          SizedBox(
                            height: 30,
                            child: Switch(
                              value: _showOnlyMissingDocs,
                              activeColor: RecreaTheme.amarillo,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (value) {
                                setState(() {
                                  _showOnlyMissingDocs = value;
                                });
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (filteredStudents.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                'Todos los documentos verificados.',
                style: TextStyle(color: RecreaTheme.textoMudo),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 90),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final room = _classrooms[index];
                  final int roomId = room['id'] as int;
                  final bool isRegular = room['type'] == 'regular';

                  final roomStudents = filteredStudents
                      .where((s) => s['classroom_id'] == roomId)
                      .toList();

                  if (roomStudents.isEmpty && _showOnlyMissingDocs) {
                    return const SizedBox.shrink();
                  }

                  final bool allRoomSelected = roomStudents.isNotEmpty &&
                      roomStudents.every(
                        (s) => _selectedStudentIdsForPrint.contains(
                          s['id'].toString(),
                        ),
                      );

                  return Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: RecreaTheme.blanco,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: RecreaTheme.bordeClaro,
                        width: 1.2,
                      ),
                    ),
                    child: Theme(
                      data: Theme.of(context).copyWith(
                        dividerColor: Colors.transparent,
                        hoverColor: Colors.transparent,
                        splashColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                      ),
                      child: ExpansionTile(
                        key: PageStorageKey<String>('aula_$roomId'),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        collapsedShape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        initiallyExpanded: false,
                        tilePadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        leading: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isRegular
                                ? RecreaTheme.turquesaSuave
                                : RecreaTheme.amarilloSuave,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            isRegular
                                ? Icons.school_rounded
                                : Icons.extension_rounded,
                            color: isRegular
                                ? RecreaTheme.turquesa
                                : RecreaTheme.amarillo,
                            size: 22,
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                room['name'].toString(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 16,
                                  color: RecreaTheme.oscuro,
                                ),
                              ),
                            ),
                            if (roomStudents.isNotEmpty)
                              IconButton(
                                tooltip: allRoomSelected
                                    ? 'Desmarcar aula'
                                    : 'Seleccionar aula para carnets',
                                icon: Icon(
                                  allRoomSelected
                                      ? Icons.check_box_rounded
                                      : Icons.check_box_outline_blank_rounded,
                                  color: allRoomSelected
                                      ? RecreaTheme.turquesa
                                      : RecreaTheme.textoMudo,
                                  size: 20,
                                ),
                                onPressed: () {
                                  setState(() {
                                    if (allRoomSelected) {
                                      for (var s in roomStudents) {
                                        _selectedStudentIdsForPrint.remove(
                                          s['id'].toString(),
                                        );
                                      }
                                    } else {
                                      for (var s in roomStudents) {
                                        _selectedStudentIdsForPrint.add(
                                          s['id'].toString(),
                                        );
                                      }
                                    }
                                  });
                                },
                              ),
                          ],
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: RecreaTheme.fondoBase,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${roomStudents.length}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: RecreaTheme.oscuro,
                            ),
                          ),
                        ),
                        children: roomStudents.isEmpty
                            ? [
                                const Padding(
                                  padding: EdgeInsets.all(16.0),
                                  child: Text(
                                    'Sin alumnos en esta aula.',
                                    style: TextStyle(
                                      color: RecreaTheme.textoMudo,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ]
                            : roomStudents.map((s) {
                                final String stId = s['id'].toString();
                                final bool isSelectedForPrint =
                                    _selectedStudentIdsForPrint.contains(stId);
                                final docsVerified =
                                    s['docs_verified'] as bool? ?? false;
                                final initial =
                                    (s['first_names'] as String)[0]
                                        .toUpperCase();

                                final studentInfo = Row(
                                  children: [
                                    Checkbox(
                                      value: isSelectedForPrint,
                                      activeColor: RecreaTheme.turquesa,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      onChanged: (val) {
                                        setState(() {
                                          if (val == true) {
                                            _selectedStudentIdsForPrint.add(
                                              stId,
                                            );
                                          } else {
                                            _selectedStudentIdsForPrint.remove(
                                              stId,
                                            );
                                          }
                                        });
                                      },
                                    ),
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: isRegular
                                          ? RecreaTheme.turquesaSuave
                                          : RecreaTheme.amarilloSuave,
                                      child: Text(
                                        initial,
                                        style: TextStyle(
                                          color: isRegular
                                              ? RecreaTheme.turquesa
                                              : RecreaTheme.amarillo,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${s['first_names']} ${s['last_names']}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 14,
                                              color: RecreaTheme.oscuro,
                                            ),
                                          ),
                                          Text(
                                            'DNI: ${s['dni']}  •  Apoderado: ${_parentByStudentId[stId]?['full_name'] ?? 'Sin vincular'}  •  Alergias: ${s['allergies'] ?? 'Ninguna'}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: RecreaTheme.textoMudo,
                                              fontWeight: FontWeight.w600,
                                            ),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                );

                                final actionButtons = Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  alignment: isMobileStudent
                                      ? WrapAlignment.end
                                      : WrapAlignment.start,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (_role == 'admin') ...[
                                      IconButton(
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          color: RecreaTheme.turquesa,
                                          size: 20,
                                        ),
                                        tooltip: 'Editar Alumno / Vincular Padre',
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: () => _showEditStudentDialog(
                                          Map<String, dynamic>.from(s),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          color: RecreaTheme.rosa,
                                          size: 20,
                                        ),
                                        tooltip: 'Eliminar Alumno',
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: () => _confirmDeleteStudent(
                                          Map<String, dynamic>.from(s),
                                        ),
                                      ),
                                    ],
                                    IconButton(
                                      icon: const Icon(
                                        Icons.badge_rounded,
                                        color: RecreaTheme.oscuro,
                                        size: 20,
                                      ),
                                      tooltip: 'Imprimir Carnet',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: () =>
                                          CarnetPdfService.printCarnets([s]),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.folder_shared_rounded,
                                        color: RecreaTheme.turquesa,
                                        size: 22,
                                      ),
                                      tooltip: 'Ver / Subir Documentos',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: () => _showStudentDocsDialog(
                                        Map<String, dynamic>.from(s),
                                      ),
                                    ),
                                    if (!docsVerified &&
                                        (_parentByStudentId[stId]?['phone']
                                                ?.toString()
                                                .isNotEmpty ??
                                            false))
                                      IconButton(
                                        icon: const Icon(
                                          Icons.chat_rounded,
                                          color: RecreaTheme.verde,
                                          size: 20,
                                        ),
                                        tooltip: 'Recordar Docs por WhatsApp',
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: () => _sendMissingDocsWhatsApp(
                                          Map<String, dynamic>.from(s),
                                        ),
                                      ),
                                    InkWell(
                                      onTap: _updatingStudentId == s['id']
                                          ? null
                                          : () => _toggleDocsVerified(
                                                s['id'] as String,
                                                docsVerified,
                                              ),
                                      borderRadius: BorderRadius.circular(10),
                                      child: AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 200,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: docsVerified
                                              ? RecreaTheme.verdeSuave
                                              : RecreaTheme.amarilloSuave,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (_updatingStudentId == s['id'])
                                              SizedBox(
                                                width: 14,
                                                height: 14,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  color: docsVerified
                                                      ? Colors.green[800]
                                                      : Colors.orange[800],
                                                ),
                                              )
                                            else
                                              Icon(
                                                docsVerified
                                                    ? Icons.verified_rounded
                                                    : Icons
                                                        .pending_actions_rounded,
                                                color: docsVerified
                                                    ? RecreaTheme.verde
                                                    : RecreaTheme.amarillo,
                                                size: 15,
                                              ),
                                            const SizedBox(width: 6),
                                            Text(
                                              docsVerified
                                                  ? 'Docs OK'
                                                  : 'Faltan Docs',
                                              style: TextStyle(
                                                fontSize: 11,
                                                height: 1.0,
                                                fontWeight: FontWeight.bold,
                                                color: docsVerified
                                                    ? Colors.green[800]
                                                    : Colors.orange[800],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                );

                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: const BoxDecoration(
                                    border: Border(
                                      top: BorderSide(
                                        color: RecreaTheme.bordeClaro,
                                        width: 0.8,
                                      ),
                                    ),
                                  ),
                                  child: isMobileStudent
                                      ? Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            studentInfo,
                                            const SizedBox(height: 10),
                                            actionButtons,
                                          ],
                                        )
                                      : Row(
                                          children: [
                                            Expanded(child: studentInfo),
                                            const SizedBox(width: 8),
                                            actionButtons,
                                          ],
                                        ),
                                );
                              }).toList(),
                      ),
                    ),
                  );
                },
                childCount: _classrooms.length,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildClassroomsGrid() {
    if (_classrooms.isEmpty) {
      return const Center(
        child: Text(
          'No hay aulas creadas aún.',
          style: TextStyle(color: RecreaTheme.textoMudo),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        int columns = constraints.maxWidth > 1000
            ? 3
            : constraints.maxWidth > 600
                ? 2
                : 1;
        final isMobile = columns == 1;

        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            isMobile ? 16 : 24,
            16,
            isMobile ? 16 : 24,
            90,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: isMobile ? 120 : 130,
            crossAxisSpacing: isMobile ? 12 : 20,
            mainAxisSpacing: isMobile ? 12 : 20,
          ),
          itemCount: _classrooms.length,
          itemBuilder: (context, i) {
            final c = _classrooms[i];
            final isRegular = c['type'] == 'regular';
            final teacherName = c['profiles'] != null
                ? c['profiles']['full_name']
                : 'Sin maestra asignada';

            return Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: RecreaTheme.blanco,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: RecreaTheme.bordeClaro, width: 1.2),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isRegular
                          ? RecreaTheme.turquesaSuave
                          : RecreaTheme.rosaSuave,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      isRegular
                          ? Icons.school_rounded
                          : Icons.extension_rounded,
                      color: isRegular
                          ? RecreaTheme.turquesa
                          : RecreaTheme.rosa,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          c['name'] as String,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 16,
                            color: RecreaTheme.oscuro,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Docente: $teacherName',
                          style: const TextStyle(
                            fontSize: 12,
                            color: RecreaTheme.textoMudo,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: RecreaTheme.fondoBase,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                isRegular ? 'Turno Mañana' : 'Terapia Tarde',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: RecreaTheme.oscuro,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (_role == 'admin')
                              InkWell(
                                onTap: () => _showAssignTeacherDialog(
                                  Map<String, dynamic>.from(c),
                                ),
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: RecreaTheme.turquesaSuave,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.edit_rounded,
                                        color: RecreaTheme.turquesa,
                                        size: 14,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'Asignar',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: RecreaTheme.turquesa,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}