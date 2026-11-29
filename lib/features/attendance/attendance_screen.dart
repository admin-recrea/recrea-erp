import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/constants/app_theme.dart';
import '../../core/utils/error_translator.dart';
import '../dashboard/qr_scanner_view.dart';

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  final _supabase = Supabase.instance.client;

  bool _isLoading = true;
  String _role = 'padre';

  // Estado para Admin / Maestra
  DateTime _selectedDate = DateTime.now();
  List<Map<String, dynamic>> _classrooms = [];
  int? _selectedClassroomId;
  List<Map<String, dynamic>> _students = [];
  Map<String, String> _attendanceByStudent = {}; // student_id -> 'presente' | 'tardanza' | 'falta'
  String _statusFilter = 'todos';
  String _searchQuery = '';
  final Set<String> _updatingIds = {};

  // Estado para Padre
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  Map<String, dynamic>? _myChild;
  List<Map<String, dynamic>> _myChildHistory = [];

  @override
  void initState() {
    super.initState();
    _initModule();
  }

  String _dateToStr(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  Future<void> _initModule() async {
    setState(() => _isLoading = true);
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) return;

      final profile = await _supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();

      _role = (profile?['role']?.toString() ?? 'padre').trim().toLowerCase();

      if (_role == 'padre') {
        await _loadParentAttendance(user.id);
      } else {
        await _loadStaffClassrooms(user.id);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo cargar la asistencia.')), backgroundColor: RecreaTheme.rosa),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadParentAttendance(String parentId) async {
    final rel = await _supabase
        .from('student_parents')
        .select('students(id, first_names, last_names, classrooms(name))')
        .eq('parent_id', parentId)
        .limit(1)
        .maybeSingle();

    if (rel != null && rel['students'] != null) {
      _myChild = Map<String, dynamic>.from(rel['students']);
      await _loadParentMonthRecords();
    }
  }

  Future<void> _loadParentMonthRecords() async {
    if (_myChild == null) return;
    final firstDay = DateTime(_selectedMonth.year, _selectedMonth.month, 1);
    final lastDay = DateTime(_selectedMonth.year, _selectedMonth.month + 1, 0);

    final res = await _supabase
        .from('attendance')
        .select('*')
        .eq('student_id', _myChild!['id'])
        .gte('date', _dateToStr(firstDay))
        .lte('date', _dateToStr(lastDay))
        .order('date', ascending: false);

    if (mounted) {
      setState(() {
        _myChildHistory = List<Map<String, dynamic>>.from(res);
      });
    }
  }

  Future<void> _loadStaffClassrooms(String userId) async {
    List<Map<String, dynamic>> rooms = [];
    if (_role == 'maestra') {
      final myRooms = await _supabase
          .from('classrooms')
          .select('*')
          .eq('teacher_id', userId)
          .order('id');
      rooms = List<Map<String, dynamic>>.from(myRooms);
    }
    if (rooms.isEmpty) {
      final allRooms = await _supabase.from('classrooms').select('*').order('id');
      rooms = List<Map<String, dynamic>>.from(allRooms);
    }

    _classrooms = rooms;
    if (_classrooms.isNotEmpty) {
      _selectedClassroomId ??= _classrooms.first['id'] as int;
      await _loadClassroomAttendance();
    }
  }

  Future<void> _loadClassroomAttendance() async {
    if (_selectedClassroomId == null) return;

    final stRes = await _supabase
        .from('students')
        .select('id, first_names, last_names, dni')
        .eq('classroom_id', _selectedClassroomId!)
        .order('first_names');

    final studentsList = List<Map<String, dynamic>>.from(stRes);
    final Map<String, String> map = {};

    if (studentsList.isNotEmpty) {
      final ids = studentsList.map((s) => s['id'].toString()).toList();
      final attRes = await _supabase
          .from('attendance')
          .select('student_id, status')
          .eq('date', _dateToStr(_selectedDate))
          .inFilter('student_id', ids);

      for (var row in attRes) {
        map[row['student_id'].toString()] = (row['status']?.toString() ?? '').toLowerCase();
      }
    }

    if (mounted) {
      setState(() {
        _students = studentsList;
        _attendanceByStudent = map;
      });
    }
  }

  Future<void> _setAttendanceStatus(String studentId, String status) async {
    if (_updatingIds.contains(studentId)) return;
    final previous = _attendanceByStudent[studentId];

    setState(() {
      _updatingIds.add(studentId);
      _attendanceByStudent[studentId] = status;
    });

    try {
      final dateStr = _dateToStr(_selectedDate);
      final existing = await _supabase
          .from('attendance')
          .select('id')
          .eq('student_id', studentId)
          .eq('date', dateStr)
          .maybeSingle();

      if (existing != null) {
        await _supabase
            .from('attendance')
            .update({'status': status})
            .eq('id', existing['id']);
      } else {
        await _supabase.from('attendance').insert({
          'student_id': studentId,
          'date': dateStr,
          'status': status,
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (previous == null) {
            _attendanceByStudent.remove(studentId);
          } else {
            _attendanceByStudent[studentId] = previous;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo guardar la asistencia.')), backgroundColor: RecreaTheme.rosa),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingIds.remove(studentId));
    }
  }

  bool _isBatchMarking = false;

  Future<void> _markAllPresent({bool onlyUnmarked = false}) async {
    if (_students.isEmpty || _isBatchMarking) return;
    setState(() => _isBatchMarking = true);

    final dateStr = _dateToStr(_selectedDate);
    try {
      for (final st in _students) {
        final stId = st['id'].toString();
        final current = _attendanceByStudent[stId];
        if (onlyUnmarked && current != null && current.isNotEmpty) {
          continue;
        }
        _attendanceByStudent[stId] = 'presente';

        final existing = await _supabase
            .from('attendance')
            .select('id')
            .eq('student_id', stId)
            .eq('date', dateStr)
            .maybeSingle();

        if (existing != null) {
          await _supabase
              .from('attendance')
              .update({'status': 'presente'})
              .eq('id', existing['id']);
        } else {
          await _supabase.from('attendance').insert({
            'student_id': stId,
            'date': dateStr,
            'status': 'presente',
          });
        }
      }
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              onlyUnmarked
                  ? 'Se marcaron Presentes a todos los alumnos pendientes.'
                  : 'Toda el aula fue marcada como Presente.',
            ),
            backgroundColor: RecreaTheme.verde,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo marcar la asistencia masiva.')), backgroundColor: RecreaTheme.rosa),
        );
      }
    } finally {
      if (mounted) setState(() => _isBatchMarking = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
        _isLoading = true;
      });
      await _loadClassroomAttendance();
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: RecreaTheme.fondoBase,
      floatingActionButton: _role != 'padre'
          ? FloatingActionButton.extended(
              heroTag: null,
              backgroundColor: RecreaTheme.turquesa,
              foregroundColor: RecreaTheme.blanco,
              tooltip: 'Escanear QR / DNI',
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const QRScannerView()),
                );
                _loadClassroomAttendance();
              },
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('Escanear QR', style: TextStyle(fontWeight: FontWeight.w900)),
            )
          : null,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: RecreaTheme.turquesa))
          : _role == 'padre'
              ? _buildParentView()
              : _buildStaffView(),
    );
  }

  // ===========================================================================
  // VISTA ADMIN / MAESTRA
  // ===========================================================================
  Widget _buildStaffView() {
    final isDesktop = MediaQuery.of(context).size.width >= 900;
    final double hPad = isDesktop ? 32 : 16;

    int presentes = 0;
    int tardanzas = 0;
    int faltas = 0;

    for (var st in _students) {
      final status = _attendanceByStudent[st['id'].toString()];
      if (status == 'presente') presentes++;
      if (status == 'tardanza') tardanzas++;
      if (status == 'falta') faltas++;
    }

    final filtered = _students.where((st) {
      if (_searchQuery.isNotEmpty) {
        final fullName = '${st['first_names'] ?? ''} ${st['last_names'] ?? ''}'.toLowerCase();
        final dni = (st['dni']?.toString() ?? '').toLowerCase();
        final q = _searchQuery.toLowerCase();
        if (!fullName.contains(q) && !dni.contains(q)) {
          return false;
        }
      }
      final status = _attendanceByStudent[st['id'].toString()] ?? 'sin_registro';
      if (_statusFilter == 'todos') return true;
      return status == _statusFilter;
    }).toList();

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(hPad, isDesktop ? 24 : 12, hPad, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. SELECTOR DE FECHA + CHIPS DE AULAS (EN FILA EN DESKTOP)
                if (isDesktop)
                  Row(
                    children: [
                      Expanded(flex: 4, child: _buildStaffDateSelector()),
                      if (_classrooms.isNotEmpty) ...[
                        const SizedBox(width: 16),
                        Expanded(flex: 6, child: _buildClassroomChipsRow()),
                      ],
                    ],
                  )
                else ...[
                  _buildStaffDateSelector(),
                  const SizedBox(height: 10),
                  if (_classrooms.isNotEmpty) ...[
                    _buildClassroomChipsRow(),
                    const SizedBox(height: 10),
                  ],
                ],
                if (isDesktop) const SizedBox(height: 12),

                // 3. 3 KPIs COMPACTOS EN 1 FILA
                Row(
                  children: [
                    Expanded(child: _buildKpi('Asistió', '$presentes', Icons.check_circle_rounded, RecreaTheme.verde)),
                    const SizedBox(width: 8),
                    Expanded(child: _buildKpi('Tardanza', '$tardanzas', Icons.schedule_rounded, RecreaTheme.amarillo)),
                    const SizedBox(width: 8),
                    Expanded(child: _buildKpi('Falta', '$faltas', Icons.cancel_rounded, RecreaTheme.rosa)),
                  ],
                ),
                const SizedBox(height: 10),

                // 4. BUSCADOR + FILTRO (DESPLEGABLE EN MÓVIL / SEGMENTADO EN DESKTOP) + BOTÓN MARCAR TODOS PRESENTES
                if (isDesktop)
                  Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: _buildAttendanceSearchField(),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 5,
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: RecreaTheme.blanco,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: RecreaTheme.bordeClaro),
                          ),
                          child: Row(
                            children: [
                              _buildFilterTab('Todos', 'todos', RecreaTheme.turquesa),
                              _buildFilterTab('Asistió', 'presente', RecreaTheme.verde),
                              _buildFilterTab('Tardanza', 'tardanza', RecreaTheme.amarillo),
                              _buildFilterTab('Falta', 'falta', RecreaTheme.rosa),
                            ],
                          ),
                        ),
                      ),
                      if (_students.isNotEmpty) ...[
                        const SizedBox(width: 12),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: RecreaTheme.verde,
                            foregroundColor: RecreaTheme.blanco,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          onPressed: _isBatchMarking
                              ? null
                              : () => _markAllPresent(onlyUnmarked: (presentes + tardanzas + faltas) > 0),
                          icon: _isBatchMarking
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Icon(Icons.done_all_rounded, size: 17),
                          label: Text(
                            (presentes + tardanzas + faltas) > 0
                                ? 'Presentes al resto'
                                : 'Todos Presentes',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                    ],
                  )
                else ...[
                  _buildAttendanceSearchField(),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _buildMobileFilterDropdown(
                          totalCount: _students.length,
                          presentCount: presentes,
                          lateCount: tardanzas,
                          absentCount: faltas,
                        ),
                      ),
                      if (_students.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: RecreaTheme.verde,
                            foregroundColor: RecreaTheme.blanco,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          onPressed: _isBatchMarking
                              ? null
                              : () => _markAllPresent(onlyUnmarked: (presentes + tardanzas + faltas) > 0),
                          icon: _isBatchMarking
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Icon(Icons.done_all_rounded, size: 17),
                          label: Text(
                            (presentes + tardanzas + faltas) > 0
                                ? 'Presentes al resto'
                                : 'Todos Presentes',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),

        // LISTA DE ALUMNOS
        if (filtered.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                'Sin registros en este filtro.',
                style: TextStyle(color: RecreaTheme.textoMudo, fontWeight: FontWeight.bold),
              ),
            ),
          )
        else if (isDesktop)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 90),
            sliver: SliverToBoxAdapter(
              child: _buildDesktopTwoColumnAttendanceStudents(filtered),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 90),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildStaffStudentAttendanceRow(filtered[index]),
                childCount: filtered.length,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAttendanceSearchField() {
    return SizedBox(
      height: 42,
      child: TextField(
        onChanged: (val) => setState(() => _searchQuery = val.trim()),
        decoration: InputDecoration(
          hintText: 'Buscar alumno o DNI...',
          prefixIcon: const Icon(Icons.search_rounded, size: 19, color: RecreaTheme.turquesa),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          filled: true,
          fillColor: RecreaTheme.blanco,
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
    );
  }

  Widget _buildStaffDateSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded, color: RecreaTheme.turquesa),
            onPressed: () async {
              setState(() {
                _selectedDate = _selectedDate.subtract(const Duration(days: 1));
                _isLoading = true;
              });
              await _loadClassroomAttendance();
              if (mounted) setState(() => _isLoading = false);
            },
          ),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_rounded, size: 16, color: RecreaTheme.turquesa),
                  const SizedBox(width: 8),
                  Text(
                    DateFormat('EEE, dd MMM yyyy').format(_selectedDate).toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: RecreaTheme.oscuro),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded, color: RecreaTheme.turquesa),
            onPressed: () async {
              setState(() {
                _selectedDate = _selectedDate.add(const Duration(days: 1));
                _isLoading = true;
              });
              await _loadClassroomAttendance();
              if (mounted) setState(() => _isLoading = false);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildClassroomChipsRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _classrooms.map((room) {
          final int roomId = room['id'] as int;
          final bool isSelected = roomId == _selectedClassroomId;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: () async {
                if (isSelected) return;
                setState(() {
                  _selectedClassroomId = roomId;
                  _isLoading = true;
                });
                await _loadClassroomAttendance();
                if (mounted) setState(() => _isLoading = false);
              },
              borderRadius: BorderRadius.circular(14),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected ? RecreaTheme.turquesa : RecreaTheme.blanco,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isSelected ? RecreaTheme.turquesa : RecreaTheme.bordeClaro,
                  ),
                ),
                child: Text(
                  room['name'].toString(),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                    color: isSelected ? RecreaTheme.blanco : RecreaTheme.oscuro,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildDesktopTwoColumnAttendanceStudents(List<Map<String, dynamic>> list) {
    final List<Widget> leftCol = [];
    final List<Widget> rightCol = [];
    for (int i = 0; i < list.length; i++) {
      final w = _buildStaffStudentAttendanceRow(list[i]);
      if (i % 2 == 0) {
        leftCol.add(w);
      } else {
        rightCol.add(w);
      }
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Column(children: leftCol)),
        const SizedBox(width: 16),
        Expanded(child: Column(children: rightCol)),
      ],
    );
  }

  Widget _buildStaffStudentAttendanceRow(Map<String, dynamic> st) {
    final stId = st['id'].toString();
    final status = _attendanceByStudent[stId];
    final name = '${st['first_names']} ${st['last_names']}';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'A';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: RecreaTheme.turquesaSuave,
            child: Text(
              initial,
              style: const TextStyle(fontWeight: FontWeight.w900, color: RecreaTheme.turquesa),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: RecreaTheme.oscuro),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  status == 'presente'
                      ? 'Presente'
                      : status == 'tardanza'
                          ? 'Tardanza'
                          : status == 'falta'
                              ? 'Falta'
                              : 'Sin marcar',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: status == 'presente'
                        ? Colors.green[700]
                        : status == 'tardanza'
                            ? Colors.orange[800]
                            : status == 'falta'
                                ? RecreaTheme.rosa
                                : RecreaTheme.textoMudo,
                  ),
                ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildStatusPill('P', 'presente', status, RecreaTheme.verde, () => _setAttendanceStatus(stId, 'presente')),
              const SizedBox(width: 6),
              _buildStatusPill('T', 'tardanza', status, RecreaTheme.amarillo, () => _setAttendanceStatus(stId, 'tardanza')),
              const SizedBox(width: 6),
              _buildStatusPill('F', 'falta', status, RecreaTheme.rosa, () => _setAttendanceStatus(stId, 'falta')),
            ],
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // VISTA PADRE (HISTORIAL MENSUAL)
  // ===========================================================================
  Widget _buildParentView() {
    final isDesktop = MediaQuery.of(context).size.width >= 900;
    if (_myChild == null) {
      return const Center(
        child: Text('Aún no tienes un alumno vinculado.', style: TextStyle(color: RecreaTheme.textoMudo)),
      );
    }

    final presentes = _myChildHistory.where((e) => e['status'] == 'presente').length;
    final tardanzas = _myChildHistory.where((e) => e['status'] == 'tardanza').length;
    final faltas = _myChildHistory.where((e) => e['status'] == 'falta').length;
    final hPad = isDesktop ? 32.0 : 16.0;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(hPad, isDesktop ? 24 : 12, hPad, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Selector de Mes
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: RecreaTheme.blanco,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: RecreaTheme.bordeClaro),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left_rounded, color: RecreaTheme.turquesa),
                        onPressed: () {
                          setState(() {
                            _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month - 1);
                          });
                          _loadParentMonthRecords();
                        },
                      ),
                      Text(
                        DateFormat('MMMM yyyy').format(_selectedMonth).toUpperCase(),
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: RecreaTheme.oscuro),
                      ),
                      IconButton(
                        icon: const Icon(Icons.chevron_right_rounded, color: RecreaTheme.turquesa),
                        onPressed: () {
                          setState(() {
                            _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month + 1);
                          });
                          _loadParentMonthRecords();
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _buildKpi('Asistió', '$presentes', Icons.check_circle_rounded, RecreaTheme.verde)),
                    const SizedBox(width: 8),
                    Expanded(child: _buildKpi('Tardanza', '$tardanzas', Icons.schedule_rounded, RecreaTheme.amarillo)),
                    const SizedBox(width: 8),
                    Expanded(child: _buildKpi('Falta', '$faltas', Icons.cancel_rounded, RecreaTheme.rosa)),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (_myChildHistory.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text('Sin registros este mes.', style: TextStyle(color: RecreaTheme.textoMudo)),
            ),
          )
        else if (isDesktop)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 32),
            sliver: SliverToBoxAdapter(
              child: _buildDesktopTwoColumnParentHistory(),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 32),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) => _buildParentAttendanceItemTile(_myChildHistory[i]),
                childCount: _myChildHistory.length,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildDesktopTwoColumnParentHistory() {
    final List<Widget> leftCol = [];
    final List<Widget> rightCol = [];
    for (int i = 0; i < _myChildHistory.length; i++) {
      final w = _buildParentAttendanceItemTile(_myChildHistory[i]);
      if (i % 2 == 0) {
        leftCol.add(w);
      } else {
        rightCol.add(w);
      }
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Column(children: leftCol)),
        const SizedBox(width: 16),
        Expanded(child: Column(children: rightCol)),
      ],
    );
  }

  Widget _buildParentAttendanceItemTile(Map<String, dynamic> item) {
    final status = (item['status']?.toString() ?? '').toLowerCase();
    final date = DateTime.parse(item['date'].toString());

    final Color color = status == 'presente'
        ? RecreaTheme.verde
        : status == 'tardanza'
            ? RecreaTheme.amarillo
            : RecreaTheme.rosa;
    final String label = status == 'presente'
        ? 'Presente'
        : status == 'tardanza'
            ? 'Tardanza'
            : 'Falta';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            DateFormat('EEEE, dd MMM').format(date),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: RecreaTheme.oscuro),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKpi(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: RecreaTheme.bordeClaro),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Text(value, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: RecreaTheme.oscuro)),
            ],
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: RecreaTheme.textoMudo)),
        ],
      ),
    );
  }

  Widget _buildMobileFilterDropdown({
    required int totalCount,
    required int presentCount,
    required int lateCount,
    required int absentCount,
  }) {
    final unmarkedCount = totalCount - (presentCount + lateCount + absentCount);
    Color activeColor = RecreaTheme.turquesa;
    if (_statusFilter == 'presente') activeColor = RecreaTheme.verde;
    if (_statusFilter == 'tardanza') activeColor = RecreaTheme.amarillo;
    if (_statusFilter == 'falta') activeColor = RecreaTheme.rosa;
    if (_statusFilter == 'sin_registro') activeColor = RecreaTheme.textoMudo;

    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: RecreaTheme.blanco,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: activeColor.withValues(alpha: 0.55), width: 1.4),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _statusFilter,
          isExpanded: true,
          borderRadius: BorderRadius.circular(16),
          icon: Icon(Icons.keyboard_arrow_down_rounded, color: activeColor, size: 20),
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w900,
            color: RecreaTheme.oscuro,
          ),
          items: [
            DropdownMenuItem(
              value: 'todos',
              child: Row(
                children: [
                  const Icon(Icons.filter_list_rounded, size: 16, color: RecreaTheme.turquesa),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Todos ($totalCount)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'presente',
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, size: 16, color: RecreaTheme.verde),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Asistió ($presentCount)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'tardanza',
              child: Row(
                children: [
                  const Icon(Icons.schedule_rounded, size: 16, color: RecreaTheme.amarillo),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tardanza ($lateCount)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'falta',
              child: Row(
                children: [
                  const Icon(Icons.cancel_rounded, size: 16, color: RecreaTheme.rosa),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Falta ($absentCount)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            if (unmarkedCount > 0)
              DropdownMenuItem(
                value: 'sin_registro',
                child: Row(
                  children: [
                    const Icon(Icons.radio_button_unchecked_rounded, size: 16, color: RecreaTheme.textoMudo),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Sin marcar ($unmarkedCount)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          onChanged: (val) {
            if (val != null) {
              setState(() => _statusFilter = val);
            }
          },
        ),
      ),
    );
  }

  Widget _buildFilterTab(String label, String value, Color activeColor) {
    final isSelected = _statusFilter == value;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _statusFilter = value),
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? activeColor : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              color: isSelected ? RecreaTheme.blanco : RecreaTheme.textoMudo,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusPill(
    String letter,
    String targetStatus,
    String? currentStatus,
    Color color,
    VoidCallback onTap,
  ) {
    final bool isSelected = currentStatus == targetStatus;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? color : RecreaTheme.fondoBase,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: isSelected ? color : RecreaTheme.bordeClaro),
        ),
        child: Text(
          letter,
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 13,
            color: isSelected ? RecreaTheme.blanco : RecreaTheme.textoMudo,
          ),
        ),
      ),
    );
  }
}