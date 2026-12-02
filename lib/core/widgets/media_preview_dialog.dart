import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/app_theme.dart';

class MediaPreviewDialog extends StatelessWidget {
  final String title;
  final String url;
  final Widget? bottomAction;
  final Widget Function(BuildContext dialogContext)? bottomActionBuilder;

  const MediaPreviewDialog({
    super.key,
    required this.title,
    required this.url,
    this.bottomAction,
    this.bottomActionBuilder,
  });

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String url,
    Widget? bottomAction,
    Widget Function(BuildContext dialogContext)? bottomActionBuilder,
  }) async {
    final lower = url.toLowerCase();
    final isPdfOrDrive = lower.endsWith('.pdf') ||
        lower.contains('drive.google.com') ||
        lower.contains('docs.google.com');

    if (isPdfOrDrive) {
      await openExternal(context, url);
      return;
    }

    await showDialog(
      context: context,
      useRootNavigator: true,
      builder: (dialogCtx) => MediaPreviewDialog(
        title: title,
        url: url,
        bottomAction: bottomAction,
        bottomActionBuilder: bottomActionBuilder,
      ),
    );
  }

  static Future<void> openExternal(BuildContext context, String rawUrl) async {
    String formattedUrl = rawUrl.trim();
    if (!formattedUrl.startsWith('http://') && !formattedUrl.startsWith('https://')) {
      formattedUrl = 'https://$formattedUrl';
    }
    final uri = Uri.parse(formattedUrl);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir el archivo externo.'),
          backgroundColor: RecreaTheme.rosa,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: RecreaTheme.blanco,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: RecreaTheme.turquesaSuave,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.zoom_in_rounded, color: RecreaTheme.turquesa, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 16,
                            color: RecreaTheme.oscuro,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const Text(
                          'Pellizca o usa la rueda para hacer zoom',
                          style: TextStyle(fontSize: 11, color: RecreaTheme.textoMudo, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Abrir en navegador',
                    onPressed: () => openExternal(context, url),
                    icon: const Icon(Icons.open_in_new_rounded, color: RecreaTheme.turquesa, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: RecreaTheme.textoMudo),
                  ),
                ],
              ),
            ),
            const Divider(color: RecreaTheme.bordeClaro, height: 1),
            // Visor interactivo
            Flexible(
              child: Container(
                width: double.infinity,
                color: RecreaTheme.fondoBase,
                child: InteractiveViewer(
                  minScale: 0.7,
                  maxScale: 4.5,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.network(
                          url,
                          fit: BoxFit.contain,
                          loadingBuilder: (context, child, loadingProgress) {
                            if (loadingProgress == null) return child;
                            return const SizedBox(
                              height: 260,
                              child: Center(
                                child: CircularProgressIndicator(color: RecreaTheme.turquesa),
                              ),
                            );
                          },
                          errorBuilder: (context, error, stackTrace) => Padding(
                            padding: const EdgeInsets.all(32.0),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.picture_as_pdf_rounded, size: 54, color: RecreaTheme.rosa),
                                const SizedBox(height: 12),
                                const Text(
                                  'Este documento no es una imagen directa (puede ser PDF o enlace).',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontWeight: FontWeight.bold, color: RecreaTheme.oscuro),
                                ),
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  onPressed: () => openExternal(context, url),
                                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                                  label: const Text('Abrir documento externo'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (bottomActionBuilder != null || bottomAction != null) ...[
              const Divider(color: RecreaTheme.bordeClaro, height: 1),
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: bottomActionBuilder != null
                    ? bottomActionBuilder!(context)
                    : bottomAction!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
