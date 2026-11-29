import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/constants/app_theme.dart';
import '../../core/utils/error_translator.dart';

class QRScannerView extends StatefulWidget {
  const QRScannerView({super.key});

  @override
  State<QRScannerView> createState() => _QRScannerViewState();
}

class _QRScannerViewState extends State<QRScannerView> {
  final _supabase = Supabase.instance.client;
  final _manualDniController = TextEditingController();
  bool _isProcessing = false;

  @override
  void dispose() {
    _manualDniController.dispose();
    super.dispose();
  }

  double _timeToDouble(String timeStr) {
    final parts = timeStr.split(':');
    if (parts.length != 2) return 8.75; // 08:45 default
    final h = int.tryParse(parts[0]) ?? 8;
    final m = int.tryParse(parts[1]) ?? 30;
    return h + (m / 60.0);
  }

  Future<void> _registerStudentByCodeOrDni(String rawInput) async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);

    final clean = rawInput.replaceFirst('RECREA-', '').trim();

    try {
      Map<String, dynamic>? studentRes = await _supabase
          .from('students')
          .select('id, first_names, last_names, dni, classrooms(name, time_entry)')
          .eq('dni', clean)
          .maybeSingle();

      studentRes ??= await _supabase
          .from('students')
          .select('id, first_names, last_names, dni, classrooms(name, time_entry)')
          .eq('qr_code_string', rawInput.trim())
          .maybeSingle();

      if (studentRes != null) {
        final today = DateTime.now();
        final todayStr = today.toIso8601String().split('T')[0];

        // Determinar automáticamente si es Presente o Tardanza (15 min de tolerancia tras time_entry)
        final String timeEntry = studentRes['classrooms']?['time_entry']?.toString() ?? '08:30';
        final double entryLimit = _timeToDouble(timeEntry) + (15 / 60.0);
        final double currentTime = today.hour + (today.minute / 60.0);
        final String computedStatus = (currentTime > entryLimit && currentTime < 14.0)
            ? 'tardanza'
            : 'presente';

        final existing = await _supabase
            .from('attendance')
            .select('id, status')
            .eq('student_id', studentRes['id'])
            .eq('date', todayStr)
            .maybeSingle();

        if (existing == null) {
          await _supabase.from('attendance').insert({
            'student_id': studentRes['id'],
            'date': todayStr,
            'status': computedStatus,
          });
        } else if (existing['status'] == 'falta') {
          await _supabase
              .from('attendance')
              .update({'status': computedStatus})
              .eq('id', existing['id']);
        }

        final fullName = '${studentRes['first_names'] ?? ''} ${studentRes['last_names'] ?? ''}'.trim();
        final statusLabel = computedStatus == 'tardanza' ? 'Tardanza registrada' : 'Asistencia registrada';

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$statusLabel: $fullName'),
              backgroundColor: computedStatus == 'tardanza' ? RecreaTheme.amarillo : RecreaTheme.verde,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Alumno no encontrado con este código o DNI.'),
              backgroundColor: RecreaTheme.rosa,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorTranslator.translate(e, fallback: 'No se pudo registrar la asistencia.')), backgroundColor: RecreaTheme.rosa),
        );
      }
    }

    await Future.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _isProcessing = false);
  }

  Future<void> _handleScan(BarcodeCapture capture) async {
    if (_isProcessing) return;
    final List<Barcode> barcodes = capture.barcodes;
    if (barcodes.isNotEmpty) {
      final String? code = barcodes.first.rawValue;
      if (code != null && code.trim().isNotEmpty) {
        await _registerStudentByCodeOrDni(code.trim());
      }
    }
  }

  void _showManualDniDialog() {
    _manualDniController.clear();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RecreaTheme.blanco,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text(
          'Registro Manual por DNI',
          style: TextStyle(fontWeight: FontWeight.w900, color: RecreaTheme.oscuro),
        ),
        content: TextField(
          controller: _manualDniController,
          keyboardType: TextInputType.number,
          maxLength: 8,
          decoration: const InputDecoration(
            labelText: 'DNI del Alumno(a)',
            hintText: 'Ej: 76543210',
            prefixIcon: Icon(Icons.badge_rounded, color: RecreaTheme.turquesa),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar', style: TextStyle(color: RecreaTheme.textoMudo)),
          ),
          ElevatedButton(
            onPressed: () {
              final dni = _manualDniController.text.trim();
              if (dni.isEmpty) return;
              Navigator.pop(ctx);
              _registerStudentByCodeOrDni(dni);
            },
            child: const Text('Registrar Ingreso'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Escanear Carnet QR', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: RecreaTheme.turquesa,
        foregroundColor: RecreaTheme.blanco,
        actions: [
          TextButton.icon(
            onPressed: _showManualDniDialog,
            style: TextButton.styleFrom(foregroundColor: RecreaTheme.blanco),
            icon: const Icon(Icons.keyboard_alt_rounded, color: RecreaTheme.blanco, size: 18),
            label: const Text('Ingresar DNI', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(onDetect: _handleScan),
          Center(
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _isProcessing ? RecreaTheme.verde : RecreaTheme.turquesa,
                  width: 4,
                ),
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
          Positioned(
            bottom: 32,
            left: 24,
            right: 24,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: RecreaTheme.oscuro.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Apunta la cámara al código QR del carnet del alumno para registrar su ingreso.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: RecreaTheme.blanco,
                      side: const BorderSide(color: RecreaTheme.turquesa, width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _showManualDniDialog,
                    icon: const Icon(Icons.dialpad_rounded, size: 16, color: RecreaTheme.turquesa),
                    label: const Text('¿Sin cámara o QR dañado? Digitar DNI', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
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
