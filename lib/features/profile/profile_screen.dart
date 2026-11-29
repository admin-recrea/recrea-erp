import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:recrea_app/features/auth/auth_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_theme.dart';
import '../../core/constants/supabase_keys.dart';
import '../../core/utils/error_translator.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  String _role = 'padre';

  Map<String, dynamic>? _profileData;
  Map<String, dynamic>? _studentData;
  Map<String, dynamic>? _emergencyData;

  // Datos extra para Maestra y Admin
  List<Map<String, dynamic>> _teacherClassrooms = [];
  int _teacherStudentsCount = 0;
  int _adminTotalStudents = 0;
  int _adminTotalClassrooms = 0;
  int _adminTotalTeachers = 0;
  List<Map<String, dynamic>> _adminUsersDirectory = [];
  Map<String, String> _savedPasswordsByUserId = {};
  Map<String, String> _savedEmailsByUserId = {};
  String _credentialsSearchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadFullProfile();
  }

  Future<void> _loadFullProfile() async {
    setState(() => _isLoading = true);
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) return;

      final profileRes = await _supabase
          .from('profiles')
          .select('*')
          .eq('id', user.id)
          .maybeSingle();

      final rawRole = (profileRes?['role']?.toString() ?? 'padre').trim().toLowerCase();
      _role = rawRole;

      Map<String, dynamic>? student;
      Map<String, dynamic>? emergency;

      if (rawRole == 'padre') {
        final relRes = await _supabase
            .from('student_parents')
            .select('students(*, classrooms(name))')
            .eq('parent_id', user.id)
            .limit(1)
            .maybeSingle();

        if (relRes != null && relRes['students'] != null) {
          student = Map<String, dynamic>.from(relRes['students']);
          final emgRes = await _supabase
              .from('emergency_pickups')
              .select('*')
              .eq('student_id', student['id'])
              .limit(1)
              .maybeSingle();
          if (emgRes != null) {
            emergency = Map<String, dynamic>.from(emgRes);
          }
        }
      } else if (rawRole == 'maestra') {
        final roomsRes = await _supabase
            .from('classrooms')
            .select('*')
            .eq('teacher_id', user.id)
            .order('id');
        final rooms = List<Map<String, dynamic>>.from(roomsRes);
        int stCount = 0;
        if (rooms.isNotEmpty) {
          final roomIds = rooms.map((r) => r['id']).toList();
          final stRes = await _supabase
              .from('students')
              .select('id')
              .inFilter('classroom_id', roomIds);
          stCount = (stRes as List).length;
        }
        _teacherClassrooms = rooms;
        _teacherStudentsCount = stCount;
      } else if (rawRole == 'admin') {
        final adminRes = await Future.wait<dynamic>([
          _supabase.from('students').select('id'),
          _supabase.from('classrooms').select('id'),
          _supabase.from('profiles').select('*').order('full_name'),
          _supabase
              .from('student_parents')
              .select('parent_id, students(first_names, last_names, dni, classrooms(name))'),
        ]);
        _adminTotalStudents = (adminRes[0] as List).length;
        _adminTotalClassrooms = (adminRes[1] as List).length;
        final allProfiles = List<Map<String, dynamic>>.from(adminRes[2] ?? []);
        final parentLinks = List<Map<String, dynamic>>.from(adminRes[3] ?? []);

        _adminTotalTeachers = allProfiles
            .where((p) => (p['role']?.toString() ?? '').toLowerCase() == 'maestra')
            .length;

        final Map<String, Map<String, dynamic>> childByParentId = {};
        for (final row in parentLinks) {
          final pid = row['parent_id']?.toString() ?? '';
          final st = row['students'];
          if (pid.isNotEmpty && st != null) {
            childByParentId[pid] = Map<String, dynamic>.from(st);
          }
        }

        // Leemos el cofre de credenciales guardado en el userMetadata de la Directora
        final meta = user.userMetadata ?? {};
        final Map<String, String> pwVault = {};
        final Map<String, String> emVault = {};
        if (meta['credentials_vault'] is Map) {
          (meta['credentials_vault'] as Map).forEach((k, v) {
            if (v != null) pwVault[k.toString()] = v.toString();
          });
        }
        if (meta['emails_vault'] is Map) {
          (meta['emails_vault'] as Map).forEach((k, v) {
            if (v != null) emVault[k.toString()] = v.toString();
          });
        }

        _savedPasswordsByUserId = pwVault;
        _savedEmailsByUserId = emVault;
        _adminUsersDirectory = allProfiles
            .where((p) => p['id']?.toString() != user.id)
            .map((p) {
          final pid = p['id'].toString();
          final child = childByParentId[pid];
          return {
            ...p,
            'child_name': child != null
                ? '${child['first_names'] ?? ''} ${child['last_names'] ?? ''}'.trim()
                : '',
            'child_dni': child?['dni']?.toString() ?? '',
            'classroom_name': child?['classrooms']?['name']?.toString() ?? '',
          };
        }).toList();
      }

      if (mounted) {
        setState(() {
          _profileData = profileRes != null
              ? Map<String, dynamic>.from(profileRes)
              : {'email': user.email};
          _studentData = student;
          _emergencyData = emergency;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showEditProfileDialog() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    final nameCtrl = TextEditingController(
      text: _profileData?['full_name']?.toString() ?? '',
    );
    final dniCtrl = TextEditingController(
      text: _profileData?['dni']?.toString() ?? '',
    );
    final phoneCtrl = TextEditingController(
      text: _profileData?['phone']?.toString() ?? '',
    );
    final addressCtrl = TextEditingController(
      text: _profileData?['address']?.toString() ?? '',
    );
    final allergiesCtrl = TextEditingController(
      text: _studentData?['allergies']?.toString() ?? 'Ninguna',
    );
    final emgNameCtrl = TextEditingController(
      text: _emergencyData?['full_name']?.toString() ?? '',
    );
    final emgPhoneCtrl = TextEditingController(
      text: _emergencyData?['phone']?.toString() ?? '',
    );
    final emgRelCtrl = TextEditingController(
      text: _emergencyData?['relationship']?.toString() ?? '',
    );

    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text(
            'Editar Mis Datos',
            style: TextStyle(fontWeight: FontWeight.w900, color: RecreaTheme.oscuro),
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'DATOS PERSONALES',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: RecreaTheme.turquesa),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Nombre Completo'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: dniCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 8,
                    decoration: const InputDecoration(labelText: 'DNI', counterText: ''),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Celular / WhatsApp'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(labelText: 'Dirección de Domicilio'),
                  ),
                  if (_role == 'padre' && _studentData != null) ...[
                    const SizedBox(height: 20),
                    const Text(
                      'DATOS MÉDICOS DEL ALUMNO(A)',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: RecreaTheme.rosa),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: allergiesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Alergias o Condición Médica',
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'CONTACTO DE EMERGENCIA / RECOJO',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: RecreaTheme.amarillo),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: emgNameCtrl,
                      decoration: const InputDecoration(labelText: 'Nombre de Emergencia'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emgRelCtrl,
                      decoration: const InputDecoration(labelText: 'Parentesco'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emgPhoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'Teléfono de Emergencia'),
                    ),
                  ],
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
                      setDialogState(() => isSaving = true);
                      try {
                        await _supabase.from('profiles').update({
                          'full_name': nameCtrl.text.trim(),
                          'dni': dniCtrl.text.trim(),
                          'phone': phoneCtrl.text.trim(),
                          'address': addressCtrl.text.trim(),
                        }).eq('id', user.id);

                        if (_role == 'padre' && _studentData != null) {
                          await _supabase.from('students').update({
                            'allergies': allergiesCtrl.text.trim().isEmpty
                                ? 'Ninguna'
                                : allergiesCtrl.text.trim(),
                          }).eq('id', _studentData!['id']);

                          if (_emergencyData != null && _emergencyData!['id'] != null) {
                            await _supabase.from('emergency_pickups').update({
                              'full_name': emgNameCtrl.text.trim(),
                              'relationship': emgRelCtrl.text.trim(),
                              'phone': emgPhoneCtrl.text.trim(),
                            }).eq('id', _emergencyData!['id']);
                          } else if (emgNameCtrl.text.trim().isNotEmpty) {
                            await _supabase.from('emergency_pickups').insert({
                              'student_id': _studentData!['id'],
                              'full_name': emgNameCtrl.text.trim(),
                              'relationship': emgRelCtrl.text.trim(),
                              'phone': emgPhoneCtrl.text.trim(),
                            });
                          }
                        }

                        ref.invalidate(sidebarUserInfoProvider);
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _loadFullProfile();

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Perfil actualizado correctamente.'),
                              backgroundColor: RecreaTheme.verde,
                            ),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ErrorTranslator.translate(e, fallback: 'No se pudieron guardar los cambios del perfil.')),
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

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: RecreaTheme.fondoBase,
        body: Center(child: CircularProgressIndicator(color: RecreaTheme.turquesa)),
      );
    }

    final isDesktop = MediaQuery.of(context).size.width >= 900;

    return Scaffold(
      backgroundColor: RecreaTheme.fondoBase,
      body: RefreshIndicator(
        color: RecreaTheme.turquesa,
        onRefresh: _loadFullProfile,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all(isDesktop ? 32.0 : 24.0),
          child: _role == 'maestra'
              ? _buildMaestraProfile(isDesktop)
              : _role == 'admin'
                  ? _buildAdminProfile(isDesktop)
                  : _buildPadreProfile(isDesktop),
        ),
      ),
    );
  }

  // ===========================================================================
  // 1. PERFIL DE PADRE / APODERADO
  // ===========================================================================
  Widget _buildPadreProfile(bool isDesktop) {
    final childName = _studentData != null
        ? '${_studentData!['first_names'] ?? ''} ${_studentData!['last_names'] ?? ''}'.trim()
        : 'Sin alumno registrado';
    final classroomName = _studentData?['classrooms']?['name']?.toString() ?? 'Por asignar';
    final parentName = _profileData?['full_name']?.toString() ?? 'Apoderado Titular';
    final photoUrl = _studentData?['photo_url']?.toString();

    final studentCard = _buildInfoCard(
      title: 'Datos del Alumno(a)',
      icon: Icons.child_care_rounded,
      color: RecreaTheme.turquesa,
      items: [
        {'label': 'Nombres', 'value': _studentData?['first_names']?.toString() ?? '-'},
        {'label': 'Apellidos', 'value': _studentData?['last_names']?.toString() ?? '-'},
        {'label': 'DNI', 'value': _studentData?['dni']?.toString() ?? '-'},
        {'label': 'Aula / Turno', 'value': classroomName},
        {'label': 'Alergias / Médicas', 'value': _studentData?['allergies']?.toString() ?? 'Ninguna'},
        {
          'label': 'Estado Documentos',
          'value': (_studentData?['docs_verified'] == true) ? 'Verificados' : 'En revisión',
        },
      ],
    );

    final parentCard = _buildInfoCard(
      title: 'Datos del Apoderado Titular',
      icon: Icons.person_rounded,
      color: RecreaTheme.verde,
      items: [
        {'label': 'Nombre Completo', 'value': parentName},
        {'label': 'DNI', 'value': _profileData?['dni']?.toString() ?? '-'},
        {'label': 'Celular / WhatsApp', 'value': _profileData?['phone']?.toString() ?? '-'},
        {'label': 'Dirección', 'value': _profileData?['address']?.toString() ?? '-'},
        {'label': 'Correo', 'value': _supabase.auth.currentUser?.email ?? '-'},
      ],
    );

    final emergencyCard = _emergencyData != null
        ? _buildInfoCard(
            title: 'Contacto de Emergencia / Recojo',
            icon: Icons.contact_emergency_rounded,
            color: RecreaTheme.amarillo,
            items: [
              {'label': 'Nombre Completo', 'value': _emergencyData?['full_name']?.toString() ?? '-'},
              {'label': 'Parentesco', 'value': _emergencyData?['relationship']?.toString() ?? '-'},
              {'label': 'DNI', 'value': _emergencyData?['dni']?.toString() ?? '-'},
              {'label': 'Teléfono', 'value': _emergencyData?['phone']?.toString() ?? '-'},
            ],
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderBanner(
          avatarText: childName.isNotEmpty ? childName[0].toUpperCase() : 'R',
          photoUrl: photoUrl,
          title: childName,
          badgeText: 'Aula: $classroomName',
          subtitle: 'Apoderado Titular: $parentName',
          accentColor: RecreaTheme.turquesa,
        ),
        const SizedBox(height: 22),
        if (isDesktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  children: [
                    studentCard,
                    if (emergencyCard != null) ...[
                      const SizedBox(height: 22),
                      emergencyCard,
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                flex: 5,
                child: parentCard,
              ),
            ],
          )
        else ...[
          studentCard,
          const SizedBox(height: 20),
          parentCard,
          if (emergencyCard != null) ...[
            const SizedBox(height: 20),
            emergencyCard,
          ],
        ],
        const SizedBox(height: 32),
      ],
    );
  }

  // ===========================================================================
  // 2. PERFIL DE MAESTRA / DOCENTE
  // ===========================================================================
  Widget _buildMaestraProfile(bool isDesktop) {
    final teacherName = _profileData?['full_name']?.toString() ?? 'Docente Recrea';
    final roomsSummary = _teacherClassrooms.isEmpty
        ? 'Sin aula asignada'
        : _teacherClassrooms.map((r) => r['name'].toString()).join(' • ');

    final personalCard = _buildInfoCard(
      title: 'Mis Datos Docentes',
      icon: Icons.school_rounded,
      color: RecreaTheme.rosa,
      items: [
        {'label': 'Nombre Completo', 'value': teacherName},
        {'label': 'Rol Institucional', 'value': 'Maestra / Especialista'},
        {'label': 'DNI', 'value': _profileData?['dni']?.toString() ?? '-'},
        {'label': 'Celular / WhatsApp', 'value': _profileData?['phone']?.toString() ?? '-'},
        {'label': 'Dirección', 'value': _profileData?['address']?.toString() ?? '-'},
        {'label': 'Correo Institucional', 'value': _supabase.auth.currentUser?.email ?? '-'},
      ],
    );

    final classroomsCard = _buildInfoCard(
      title: 'Aulas y Horarios a Cargo',
      icon: Icons.meeting_room_rounded,
      color: RecreaTheme.turquesa,
      items: _teacherClassrooms.isEmpty
          ? [
              {'label': 'Estado', 'value': 'Aún no tienes aulas asignadas por Dirección'},
            ]
          : _teacherClassrooms.map((r) {
              final mode = r['type'] == 'regular' ? 'Turno Mañana' : 'Tarde / Taller';
              final schedule =
                  'Ingreso: ${r['time_entry'] ?? '08:30'} • Salida: ${r['time_exit'] ?? '12:30'}';
              return {
                'label': '${r['name']} ($mode)',
                'value': schedule,
              };
            }).toList(),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderBanner(
          avatarText: teacherName.isNotEmpty ? teacherName[0].toUpperCase() : 'M',
          title: teacherName,
          badgeText: 'Docente de Aula • $_teacherStudentsCount alumnos a cargo',
          subtitle: 'Aulas: $roomsSummary',
          accentColor: RecreaTheme.rosa,
        ),
        const SizedBox(height: 22),
        if (isDesktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: personalCard),
              const SizedBox(width: 22),
              Expanded(child: classroomsCard),
            ],
          )
        else ...[
          personalCard,
          const SizedBox(height: 20),
          classroomsCard,
        ],
        const SizedBox(height: 32),
      ],
    );
  }

  // ===========================================================================
  // 3. PERFIL DE DIRECTORA / ADMIN
  // ===========================================================================
  Widget _buildAdminProfile(bool isDesktop) {
    final adminName = _profileData?['full_name']?.toString() ?? 'Directora RECREA';

    final accountCard = _buildInfoCard(
      title: 'Datos de Cuenta Directiva',
      icon: Icons.admin_panel_settings_rounded,
      color: RecreaTheme.turquesa,
      items: [
        {'label': 'Nombre Completo', 'value': adminName},
        {'label': 'Cargo', 'value': 'Directora / Administradora General'},
        {'label': 'DNI', 'value': _profileData?['dni']?.toString() ?? '-'},
        {'label': 'Celular / WhatsApp', 'value': _profileData?['phone']?.toString() ?? '-'},
        {'label': 'Correo Oficial', 'value': _supabase.auth.currentUser?.email ?? '-'},
      ],
    );

    final summaryCard = _buildInfoCard(
      title: 'Resumen Institucional Activo',
      icon: Icons.analytics_rounded,
      color: RecreaTheme.verde,
      items: [
        {'label': 'Alumnos Matriculados', 'value': '$_adminTotalStudents alumnos'},
        {'label': 'Aulas y Talleres', 'value': '$_adminTotalClassrooms ambientes'},
        {'label': 'Plana Docente', 'value': '$_adminTotalTeachers maestras registradas'},
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderBanner(
          avatarText: adminName.isNotEmpty ? adminName[0].toUpperCase() : 'D',
          title: adminName,
          badgeText: 'Dirección General • Administrador ERP',
          subtitle: 'Centro Infantil Recrea',
          accentColor: RecreaTheme.turquesa,
        ),
        const SizedBox(height: 22),
        if (isDesktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: accountCard),
              const SizedBox(width: 22),
              Expanded(child: summaryCard),
            ],
          )
        else ...[
          accountCard,
          const SizedBox(height: 20),
          summaryCard,
        ],
        const SizedBox(height: 24),
        _buildAdminCredentialsVaultSection(isDesktop),
        const SizedBox(height: 32),
      ],
    );
  }

  String _resolveUserEmail(Map<String, dynamic> u) {
    final uid = u['id'].toString();
    if (_savedEmailsByUserId[uid]?.isNotEmpty == true) {
      return _savedEmailsByUserId[uid]!;
    }
    final dbEmail = u['email']?.toString() ?? '';
    if (dbEmail.isNotEmpty) return dbEmail;
    return 'Sin correo anotado (toca Editar)';
  }

  String _resolveUserPassword(Map<String, dynamic> u) {
    final uid = u['id'].toString();
    if (_savedPasswordsByUserId[uid]?.isNotEmpty == true) {
      return _savedPasswordsByUserId[uid]!;
    }
    final childDni = u['child_dni']?.toString() ?? '';
    final userDni = u['dni']?.toString() ?? '';
    if (userDni.isNotEmpty) return userDni;
    if (childDni.isNotEmpty) return childDni;
    return '123456';
  }

  Future<void> _showEditUserCredentialDialog(Map<String, dynamic> u) async {
    final uid = u['id'].toString();
    final currentEmail = _savedEmailsByUserId[uid] ?? (u['email']?.toString() ?? '');
    final currentPw = _resolveUserPassword(u);

    final emailCtrl = TextEditingController(text: currentEmail);
    final pwCtrl = TextEditingController(text: currentPw);
    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: Text(
            'Credenciales de ${u['full_name'] ?? 'Usuario'}',
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: RecreaTheme.oscuro),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Anota aquí el correo y la contraseña asignada a este usuario para tenerlos siempre guardados en tu directorio y poder reenviárselos por WhatsApp cuando los olvide:',
                  style: TextStyle(fontSize: 12.5, color: RecreaTheme.textoMudo, height: 1.35),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Correo de acceso',
                    prefixIcon: Icon(Icons.mail_outline_rounded, color: RecreaTheme.turquesa),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pwCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Contraseña asignada',
                    prefixIcon: Icon(Icons.key_rounded, color: RecreaTheme.rosa),
                  ),
                ),
              ],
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
                      setDialogState(() => isSaving = true);
                      try {
                        final newEmail = emailCtrl.text.trim();
                        final newPw = pwCtrl.text.trim();

                        // Si está instalada la función SQL en Supabase, también actualiza la contraseña real y correo en auth.users
                        try {
                          await _supabase.rpc(
                            'admin_update_user_credentials',
                            params: {
                              'p_user_id': uid,
                              'p_email': newEmail,
                              'p_password': newPw,
                            },
                          );
                        } catch (_) {}

                        _savedEmailsByUserId[uid] = newEmail;
                        _savedPasswordsByUserId[uid] = newPw;

                        await _supabase.auth.updateUser(
                          UserAttributes(
                            data: {
                              'credentials_vault': _savedPasswordsByUserId,
                              'emails_vault': _savedEmailsByUserId,
                            },
                          ),
                        );

                        if (mounted) {
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Credenciales guardadas en el directorio de Dirección.'),
                              backgroundColor: RecreaTheme.verde,
                            ),
                          );
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo guardar la credencial.')),
                              backgroundColor: RecreaTheme.rosa,
                            ),
                          );
                        }
                      } finally {
                        if (ctx.mounted) setDialogState(() => isSaving = false);
                      }
                    },
              child: Text(isSaving ? 'Guardando...' : 'Guardar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateNewUserAccountDialog() async {
    final nameCtrl = TextEditingController();
    final dniCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final pwCtrl = TextEditingController();
    String selectedRole = 'padre';
    bool isCreating = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: RecreaTheme.blanco,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text(
            'Crear Cuenta de Acceso (Intranet)',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: RecreaTheme.oscuro),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Crea las credenciales para un Padre nuevo (quien entrará directamente al formulario de Matrícula) o una Maestra:',
                    style: TextStyle(fontSize: 12.5, color: RecreaTheme.textoMudo, height: 1.35),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    value: selectedRole,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Rol del Usuario',
                      prefixIcon: Icon(Icons.badge_rounded, color: RecreaTheme.turquesa),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'padre',
                        child: Text('Padre / Apoderado (Entra a Matrícula)', overflow: TextOverflow.ellipsis),
                      ),
                      DropdownMenuItem(
                        value: 'maestra',
                        child: Text('Maestra / Docente', overflow: TextOverflow.ellipsis),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => selectedRole = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nombre y Apellidos',
                      prefixIcon: Icon(Icons.person_outline_rounded, color: RecreaTheme.turquesa),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: dniCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 8,
                    onChanged: (val) {
                      if (pwCtrl.text.isEmpty || pwCtrl.text == val.substring(0, val.length - 1)) {
                        pwCtrl.text = val;
                      }
                    },
                    decoration: const InputDecoration(
                      labelText: 'DNI (8 dígitos)',
                      counterText: '',
                      prefixIcon: Icon(Icons.credit_card_rounded, color: RecreaTheme.turquesa),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Celular / WhatsApp',
                      prefixIcon: Icon(Icons.phone_android_rounded, color: RecreaTheme.verde),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Correo Electrónico de Acceso',
                      prefixIcon: Icon(Icons.mail_outline_rounded, color: RecreaTheme.rosa),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pwCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Contraseña (mínimo 6 caracteres)',
                      prefixIcon: Icon(Icons.key_rounded, color: RecreaTheme.rosa),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isCreating ? null : () => Navigator.pop(ctx),
              child: const Text('Cancelar', style: TextStyle(color: RecreaTheme.textoMudo)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: RecreaTheme.turquesa),
              onPressed: isCreating
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      final dni = dniCtrl.text.trim();
                      final phone = phoneCtrl.text.trim();
                      final email = emailCtrl.text.trim();
                      final pw = pwCtrl.text.trim();

                      if (name.isEmpty || email.isEmpty || pw.length < 6) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Completa el nombre, correo y una contraseña de al menos 6 caracteres.'),
                            backgroundColor: RecreaTheme.amarillo,
                          ),
                        );
                        return;
                      }

                      setDialogState(() => isCreating = true);
                      try {
                        String? newUserId;

                        // Llamamos a la función RPC en Supabase que crea o recupera el usuario en auth.users + public.profiles
                        final rpcRes = await _supabase.rpc(
                          'admin_create_user_account',
                          params: {
                            'p_email': email,
                            'p_password': pw,
                            'p_full_name': name,
                            'p_dni': dni,
                            'p_phone': phone,
                            'p_role': selectedRole,
                          },
                        );

                        if (rpcRes != null) {
                          newUserId = rpcRes.toString();
                        }

                        if (newUserId == null || newUserId.isEmpty) {
                          throw Exception('No se obtuvo el ID del nuevo usuario.');
                        }

                        // Guardamos su correo y contraseña en el directorio de la Directora
                        _savedEmailsByUserId[newUserId] = email;
                        _savedPasswordsByUserId[newUserId] = pw;
                        await _supabase.auth.updateUser(
                          UserAttributes(
                            data: {
                              'credentials_vault': _savedPasswordsByUserId,
                              'emails_vault': _savedEmailsByUserId,
                            },
                          ),
                        );

                        if (ctx.mounted) Navigator.pop(ctx);
                        await _loadFullProfile();

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('¡Cuenta de $name creada y guardada en tu directorio!'),
                              backgroundColor: RecreaTheme.verde,
                            ),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          String detail = '';
                          if (e is PostgrestException) {
                            detail = e.message;
                          } else {
                            detail = e.toString();
                          }
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('No se pudo crear la cuenta: $detail'),
                              backgroundColor: RecreaTheme.rosa,
                              duration: const Duration(seconds: 6),
                            ),
                          );
                        }
                      } finally {
                        if (ctx.mounted) setDialogState(() => isCreating = false);
                      }
                    },
              icon: isCreating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                    )
                  : const Icon(Icons.person_add_alt_1_rounded, size: 18),
              label: Text(isCreating ? 'Creando...' : 'Crear Cuenta'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sendCredentialsViaWhatsApp(Map<String, dynamic> u) async {
    final phoneRaw = u['phone']?.toString().replaceAll(RegExp(r'[^0-9]'), '') ?? '';
    if (phoneRaw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Este usuario aún no tiene un número de celular/WhatsApp registrado.'),
          backgroundColor: RecreaTheme.amarillo,
        ),
      );
      return;
    }
    final fullPhone = phoneRaw.startsWith('51') ? phoneRaw : '51$phoneRaw';
    final email = _resolveUserEmail(u);
    final pw = _resolveUserPassword(u);
    final name = u['full_name']?.toString() ?? 'Apoderado(a)';

    final msg = 'Hola $name, te compartimos tus credenciales oficiales de acceso a la Intranet RECREA:\n\n'
        '• Correo: $email\n'
        '• Contraseña: $pw\n\n'
        'Saludos, Dirección RECREA.';

    final uri = Uri.parse('https://wa.me/$fullPhone?text=${Uri.encodeComponent(msg)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Widget _buildAdminCredentialsVaultSection(bool isDesktop) {
    final filteredUsers = _adminUsersDirectory.where((u) {
      if (_credentialsSearchQuery.isEmpty) return true;
      final q = _credentialsSearchQuery.toLowerCase();
      final name = (u['full_name']?.toString() ?? '').toLowerCase();
      final dni = (u['dni']?.toString() ?? '').toLowerCase();
      final child = (u['child_name']?.toString() ?? '').toLowerCase();
      final email = _resolveUserEmail(u).toLowerCase();
      return name.contains(q) || dni.contains(q) || child.contains(q) || email.contains(q);
    }).toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: RecreaTheme.rosaSuave,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.vpn_key_rounded, color: RecreaTheme.rosa, size: 20),
                  ),
                  const SizedBox(width: 12),
                  const Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Directorio de Credenciales y Accesos (Intranet)',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: RecreaTheme.oscuro),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Consulta o reenvía por WhatsApp el correo y contraseña de padres y maestras en 1 clic.',
                          style: TextStyle(fontSize: 12, color: RecreaTheme.textoMudo, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: isDesktop ? 260 : double.infinity,
                    height: 42,
                    child: TextField(
                      onChanged: (val) => setState(() => _credentialsSearchQuery = val.trim()),
                      decoration: InputDecoration(
                        hintText: 'Buscar padre, alumno o maestra...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18, color: RecreaTheme.turquesa),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                        filled: true,
                        fillColor: RecreaTheme.fondoBase,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: RecreaTheme.bordeClaro),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: RecreaTheme.bordeClaro),
                        ),
                      ),
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: RecreaTheme.turquesa,
                      foregroundColor: RecreaTheme.blanco,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _showCreateNewUserAccountDialog,
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                    label: const Text(
                      'Crear Cuenta',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (filteredUsers.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: Center(
                child: Text(
                  'No se encontraron usuarios con ese criterio.',
                  style: TextStyle(color: RecreaTheme.textoMudo, fontWeight: FontWeight.bold),
                ),
              ),
            )
          else
            ...filteredUsers.map((u) {
              final role = (u['role']?.toString() ?? 'padre').toLowerCase();
              final isTeacher = role == 'maestra';
              final fullName = u['full_name']?.toString() ?? 'Usuario';
              final childName = u['child_name']?.toString() ?? '';
              final roomName = u['classroom_name']?.toString() ?? '';
              final email = _resolveUserEmail(u);
              final pw = _resolveUserPassword(u);

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: RecreaTheme.fondoBase,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: RecreaTheme.bordeClaro),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 19,
                          backgroundColor: isTeacher ? RecreaTheme.rosaSuave : RecreaTheme.turquesaSuave,
                          child: Icon(
                            isTeacher ? Icons.school_rounded : Icons.family_restroom_rounded,
                            size: 18,
                            color: isTeacher ? RecreaTheme.rosa : RecreaTheme.turquesa,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      fullName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 14,
                                        color: RecreaTheme.oscuro,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: isTeacher ? RecreaTheme.rosaSuave : RecreaTheme.turquesaSuave,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      isTeacher ? 'Maestra' : 'Padre',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w900,
                                        color: isTeacher ? RecreaTheme.rosa : RecreaTheme.turquesa,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (childName.isNotEmpty)
                                Text(
                                  'Alumno(a): $childName ${roomName.isNotEmpty ? '($roomName)' : ''}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: RecreaTheme.textoMudo,
                                  ),
                                ),
                              const SizedBox(height: 4),
                              Text(
                                'Correo: $email   •   Clave: $pw',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: RecreaTheme.oscuro,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Editar correo / clave anotada',
                          onPressed: () => _showEditUserCredentialDialog(u),
                          icon: const Icon(Icons.edit_note_rounded, color: RecreaTheme.turquesa, size: 22),
                        ),
                        IconButton(
                          tooltip: 'Copiar credenciales',
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(
                                text: 'Intranet RECREA\nUsuario: $fullName\nCorreo: $email\nContraseña: $pw',
                              ),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Credenciales de $fullName copiadas al portapapeles.'),
                                backgroundColor: RecreaTheme.turquesa,
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, color: RecreaTheme.oscuro, size: 19),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: RecreaTheme.verde,
                            foregroundColor: RecreaTheme.blanco,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => _sendCredentialsViaWhatsApp(u),
                          icon: const Icon(Icons.chat_rounded, size: 15),
                          label: const Text(
                            'Enviar WhatsApp',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildHeaderBanner({
    required String avatarText,
    String? photoUrl,
    required String title,
    required String badgeText,
    required String subtitle,
    required Color accentColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 14,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 34,
                backgroundColor: accentColor.withValues(alpha: 0.15),
                backgroundImage:
                    (photoUrl != null && photoUrl.isNotEmpty) ? NetworkImage(photoUrl) : null,
                child: (photoUrl == null || photoUrl.isEmpty)
                    ? Text(
                        avatarText,
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          color: accentColor,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 16),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: RecreaTheme.oscuro,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: RecreaTheme.textoMudo,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: RecreaTheme.blanco,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _showEditProfileDialog,
            icon: const Icon(Icons.edit_rounded, size: 17),
            label: const Text('Editar Perfil', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard({
    required String title,
    required IconData icon,
    required Color color,
    required List<Map<String, Object?>> items,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: RecreaTheme.oscuro,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 155,
                    child: Text(
                      item['label']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: RecreaTheme.textoMudo,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      item['value']?.toString() ?? '-',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: RecreaTheme.oscuro,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
