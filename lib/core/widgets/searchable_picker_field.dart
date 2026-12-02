import 'package:flutter/material.dart';
import '../constants/app_theme.dart';

class SearchablePickerItem {
  final String id;
  final String title;
  final String? subtitle;
  final String searchText;

  const SearchablePickerItem({
    required this.id,
    required this.title,
    this.subtitle,
    required this.searchText,
  });
}

/// Selector buscable inline (escalable a 1,000+ alumnos o padres) sin overlays
/// que se corten dentro de AlertDialogs en Web o Móvil.
class SearchablePickerField extends StatefulWidget {
  final String label;
  final String hintText;
  final List<SearchablePickerItem> items;
  final String? selectedId;
  final ValueChanged<String?> onSelected;
  final IconData icon;
  final bool allowClear;

  const SearchablePickerField({
    super.key,
    required this.label,
    this.hintText = 'Escribe nombre, apellido o DNI...',
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.icon = Icons.person_search_rounded,
    this.allowClear = true,
  });

  @override
  State<SearchablePickerField> createState() => _SearchablePickerFieldState();
}

class _SearchablePickerFieldState extends State<SearchablePickerField> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _isSearching = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() {
      if (mounted && _focusNode.hasFocus) {
        setState(() => _isSearching = true);
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  SearchablePickerItem? get _selectedItem {
    if (widget.selectedId == null) return null;
    for (final item in widget.items) {
      if (item.id == widget.selectedId) return item;
    }
    return null;
  }

  List<SearchablePickerItem> _filteredItems() {
    final cleanQuery = _query.trim().toLowerCase();
    if (cleanQuery.isEmpty) {
      return widget.items.take(15).toList();
    }
    final tokens = cleanQuery.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    return widget.items.where((item) {
      final hay = item.searchText.toLowerCase();
      return tokens.every((token) => hay.contains(token));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedItem;

    // Si hay un elemento seleccionado y no estamos editando, mostramos tarjeta compacta
    if (selected != null && !_isSearching) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: RecreaTheme.textoMudo,
            ),
          ),
          const SizedBox(height: 6),
          InkWell(
            onTap: () {
              setState(() {
                _isSearching = true;
                _query = '';
                _searchCtrl.clear();
              });
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _focusNode.requestFocus();
              });
            },
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: RecreaTheme.turquesaSuave,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: RecreaTheme.turquesa.withValues(alpha: 0.45),
                  width: 1.2,
                ),
              ),
              child: Row(
                children: [
                  Icon(widget.icon, color: RecreaTheme.turquesa, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          selected.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                            color: RecreaTheme.oscuro,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (selected.subtitle != null &&
                            selected.subtitle!.isNotEmpty)
                          Text(
                            selected.subtitle!,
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
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      setState(() {
                        _isSearching = true;
                        _query = '';
                        _searchCtrl.clear();
                      });
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _focusNode.requestFocus();
                      });
                    },
                    child: const Text(
                      'Cambiar',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: RecreaTheme.turquesa,
                      ),
                    ),
                  ),
                  if (widget.allowClear)
                    IconButton(
                      tooltip: 'Quitar selección',
                      padding: const EdgeInsets.only(left: 4),
                      constraints: const BoxConstraints(),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: RecreaTheme.textoMudo,
                      ),
                      onPressed: () {
                        widget.onSelected(null);
                        setState(() {
                          _isSearching = true;
                          _query = '';
                          _searchCtrl.clear();
                        });
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final allMatches = _filteredItems();
    final visibleMatches = allMatches.take(15).toList();
    final showSuggestions = _isSearching || _query.isNotEmpty || selected == null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _searchCtrl,
          focusNode: _focusNode,
          onChanged: (val) => setState(() {
            _query = val;
            _isSearching = true;
          }),
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hintText,
            prefixIcon: Icon(widget.icon, color: RecreaTheme.turquesa, size: 20),
            suffixIcon: _query.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    onPressed: () => setState(() {
                      _searchCtrl.clear();
                      _query = '';
                    }),
                  )
                : (selected != null
                    ? IconButton(
                        tooltip: 'Volver al seleccionado',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() => _isSearching = false),
                      )
                    : null),
          ),
        ),
        if (showSuggestions) ...[
          const SizedBox(height: 6),
          Container(
            constraints: const BoxConstraints(maxHeight: 190),
            decoration: BoxDecoration(
              color: RecreaTheme.fondoBase,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: RecreaTheme.bordeClaro, width: 1.2),
            ),
            child: visibleMatches.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: Center(
                      child: Text(
                        'No se encontraron coincidencias.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: RecreaTheme.textoMudo,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: visibleMatches.length +
                        (allMatches.length > visibleMatches.length ? 1 : 0),
                    separatorBuilder: (_, __) => const Divider(
                      height: 1,
                      color: RecreaTheme.bordeClaro,
                    ),
                    itemBuilder: (context, index) {
                      if (index == visibleMatches.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Text(
                            'Mostrando ${visibleMatches.length} de ${allMatches.length} resultados. Escribe más letras o el DNI para filtrar.',
                            style: const TextStyle(
                              fontSize: 11,
                              color: RecreaTheme.textoMudo,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        );
                      }

                      final item = visibleMatches[index];
                      final isSelected = item.id == widget.selectedId;
                      return InkWell(
                        onTap: () {
                          widget.onSelected(item.id);
                          setState(() {
                            _isSearching = false;
                            _query = '';
                            _searchCtrl.clear();
                          });
                          _focusNode.unfocus();
                        },
                        child: Container(
                          color: isSelected
                              ? RecreaTheme.turquesaSuave
                              : Colors.transparent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: isSelected
                                            ? FontWeight.w900
                                            : FontWeight.w700,
                                        color: RecreaTheme.oscuro,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (item.subtitle != null &&
                                        item.subtitle!.isNotEmpty)
                                      Text(
                                        item.subtitle!,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: RecreaTheme.textoMudo,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                const Icon(
                                  Icons.check_circle_rounded,
                                  size: 16,
                                  color: RecreaTheme.turquesa,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ],
    );
  }
}
