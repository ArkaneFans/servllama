import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class OutlinedTextSetting extends StatefulWidget {
  const OutlinedTextSetting({
    super.key,
    required this.label,
    this.description,
    this.descriptionWidget,
    this.hintText,
    required this.value,
    required this.onChanged,
    this.keyboardType,
    this.obscureText = false,
    this.inputFormatters,
    this.minLines,
    this.maxLines = 1,
    this.errorText,
    this.autocorrect = true,
  }) : assert(description == null || descriptionWidget == null);

  final String label;
  final String? description;
  final Widget? descriptionWidget;
  final String? hintText;
  final String value;
  final ValueChanged<String> onChanged;
  final TextInputType? keyboardType;
  final bool obscureText;
  final List<TextInputFormatter>? inputFormatters;
  final int? minLines;
  final int? maxLines;
  final String? errorText;
  final bool autocorrect;

  @override
  State<OutlinedTextSetting> createState() => _OutlinedTextSettingState();
}

class _OutlinedTextSettingState extends State<OutlinedTextSetting> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
  }

  @override
  void didUpdateWidget(covariant OutlinedTextSetting oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text == widget.value) {
      return;
    }
    _controller.value = TextEditingValue(
      text: widget.value,
      selection: TextSelection.collapsed(offset: widget.value.length),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (widget.description != null || widget.descriptionWidget != null) ...[
          const SizedBox(height: 2),
          DefaultTextStyle.merge(
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.35,
            ),
            child: widget.descriptionWidget ?? Text(widget.description!),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _controller,
          keyboardType: widget.keyboardType,
          obscureText: widget.obscureText,
          inputFormatters: widget.inputFormatters,
          minLines: widget.minLines,
          maxLines: widget.maxLines,
          autocorrect: widget.autocorrect,
          enableSuggestions: widget.autocorrect,
          smartQuotesType: widget.autocorrect ? null : SmartQuotesType.disabled,
          smartDashesType: widget.autocorrect ? null : SmartDashesType.disabled,
          onChanged: widget.onChanged,
          decoration: InputDecoration(
            hintText: widget.hintText,
            errorText: widget.errorText,
            errorMaxLines: 4,
          ),
        ),
      ],
    );
  }
}
