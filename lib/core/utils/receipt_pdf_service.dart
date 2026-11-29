import 'package:flutter/services.dart' show rootBundle, Uint8List, ByteData;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class ReceiptPdfService {
  static const PdfColor _turquesa = PdfColor.fromInt(0xFF38C5FD);
  static const PdfColor _turquesaSuave = PdfColor.fromInt(0xFFE0F6FF);
  static const PdfColor _verde = PdfColor.fromInt(0xFF4CAF50);
  static const PdfColor _verdeSuave = PdfColor.fromInt(0xFFE8F5E9);
  static const PdfColor _oscuro = PdfColor.fromInt(0xFF1E293B);
  static const PdfColor _textoMudo = PdfColor.fromInt(0xFF64748B);
  static const PdfColor _fondoBase = PdfColor.fromInt(0xFFF4F8FB);
  static const PdfColor _bordeClaro = PdfColor.fromInt(0xFFE2E8F0);

  static Future<void> printReceipt({
    required Map<String, dynamic> payment,
    required String studentName,
    String? studentDni,
    String? classroomName,
  }) async {
    final pdf = pw.Document();

    final fontRegular = await PdfGoogleFonts.nunitoSemiBold();
    final fontBold = await PdfGoogleFonts.nunitoExtraBold();

    pw.MemoryImage? logoImage;
    try {
      final ByteData logoBytes = await rootBundle.load('assets/images/letras_large.png');
      logoImage = pw.MemoryImage(logoBytes.buffer.asUint8List());
    } catch (_) {
      logoImage = null;
    }

    final String concept = payment['concept']?.toString() ?? 'Pensión Escolar';
    final String amount = payment['amount']?.toString() ?? '0.00';
    final String method = payment['payment_method']?.toString() ?? 'Transferencia / Yape';
    final String opNumber = payment['operation_number']?.toString() ?? 'S/N';
    final String receiptId = payment['id']?.toString().substring(0, (payment['id'].toString().length).clamp(0, 8)).toUpperCase() ?? 'REC-001';

    final String createdAt = payment['created_at'] != null
        ? DateFormat('dd/MM/yyyy HH:mm').format(DateTime.parse(payment['created_at'].toString()).toLocal())
        : DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    final String validatedAt = payment['validated_at'] != null
        ? DateFormat('dd/MM/yyyy HH:mm').format(DateTime.parse(payment['validated_at'].toString()).toLocal())
        : createdAt;

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5,
        margin: const pw.EdgeInsets.all(24),
        theme: pw.ThemeData.withFont(base: fontRegular, bold: fontBold),
        build: (context) {
          return pw.Container(
            padding: const pw.EdgeInsets.all(20),
            decoration: pw.BoxDecoration(
              color: PdfColors.white,
              borderRadius: pw.BorderRadius.circular(16),
              border: pw.Border.all(color: _bordeClaro, width: 1.5),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                // Cabecera
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    if (logoImage != null)
                      pw.Image(logoImage, height: 32, fit: pw.BoxFit.contain)
                    else
                      pw.Text(
                        'RECREA CENTRO INFANTIL',
                        style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16, color: _turquesa),
                      ),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: pw.BoxDecoration(
                        color: _verdeSuave,
                        borderRadius: pw.BorderRadius.circular(8),
                        border: pw.Border.all(color: _verde, width: 1),
                      ),
                      child: pw.Text(
                        'PAGO VALIDADO',
                        style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: _verde),
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 12),
                pw.Divider(color: _bordeClaro),
                pw.SizedBox(height: 10),

                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('CONSTANCIA DE PAGO', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _oscuro)),
                        pw.Text('Recibo N° $receiptId', style: const pw.TextStyle(fontSize: 10, color: _textoMudo)),
                      ],
                    ),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: pw.BoxDecoration(
                        color: _turquesaSuave,
                        borderRadius: pw.BorderRadius.circular(10),
                      ),
                      child: pw.Text(
                        'S/ $amount',
                        style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: _turquesa),
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 18),

                // Datos del Alumno
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(12),
                  decoration: pw.BoxDecoration(
                    color: _fondoBase,
                    borderRadius: pw.BorderRadius.circular(10),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('DATOS DEL ALUMNO(A)', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: _textoMudo)),
                      pw.SizedBox(height: 6),
                      _rowItem('Alumno(a):', studentName),
                      if (studentDni != null && studentDni.isNotEmpty) _rowItem('DNI:', studentDni),
                      if (classroomName != null && classroomName.isNotEmpty) _rowItem('Aula:', classroomName),
                    ],
                  ),
                ),
                pw.SizedBox(height: 12),

                // Detalle de la Operación
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(12),
                  decoration: pw.BoxDecoration(
                    color: _fondoBase,
                    borderRadius: pw.BorderRadius.circular(10),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('DETALLE DE LA OPERACIÓN', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: _textoMudo)),
                      pw.SizedBox(height: 6),
                      _rowItem('Concepto:', concept),
                      _rowItem('Medio de Pago:', method),
                      _rowItem('N° de Operación:', opNumber),
                      _rowItem('Fecha de Envío:', createdAt),
                      _rowItem('Fecha de Validación:', validatedAt),
                    ],
                  ),
                ),

                pw.Spacer(),
                pw.Divider(color: _bordeClaro),
                pw.SizedBox(height: 6),
                pw.Center(
                  child: pw.Text(
                    'Centro Infantil Recrea • Intranet Oficial de Tesorería',
                    style: const pw.TextStyle(fontSize: 8, color: _textoMudo),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    final Uint8List pdfBytes = await pdf.save();
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdfBytes,
      name: 'Recibo_${concept.replaceAll(' ', '_')}_$studentName.pdf',
    );
  }

  static pw.Widget _rowItem(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: const pw.TextStyle(fontSize: 9.5, color: _textoMudo)),
          pw.Text(value, style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: _oscuro)),
        ],
      ),
    );
  }
}
