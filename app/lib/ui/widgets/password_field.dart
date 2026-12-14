import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/i18n.dart';

/// Bouton « œil » pour afficher ou masquer un secret pendant la saisie.
class _Eye extends StatelessWidget {
  const _Eye({required this.hidden, required this.onTap});
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tr(hidden ? 'Afficher' : 'Masquer'),
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
        icon: Icon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
      );
}

InputDecoration _withEye(InputDecoration? d, bool secret, bool hidden, VoidCallback toggle) {
  final base = d ?? const InputDecoration();
  if (!secret) return base;
  final eye = _Eye(hidden: hidden, onTap: toggle);
  return base.copyWith(
    suffixIcon: base.suffixIcon == null ? eye : Row(mainAxisSize: MainAxisSize.min, children: [base.suffixIcon!, eye]),
  );
}

/// Champ de mot de passe (ou de clé) : même usage que [TextField], avec un œil pour voir ce qu'on tape.
class PasswordTextField extends StatefulWidget {
  const PasswordTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.decoration,
    this.obscureText = true,
    this.keyboardType,
    this.textInputAction,
    this.style,
    this.textAlign = TextAlign.start,
    this.autofocus = false,
    this.readOnly = false,
    this.enabled,
    this.maxLength,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
    this.inputFormatters,
    this.autofillHints,
    this.autocorrect = false,
    this.enableSuggestions = false,
    this.maxLines = 1,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final InputDecoration? decoration;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextStyle? style;
  final TextAlign textAlign;
  final bool autofocus;
  final bool readOnly;
  final bool? enabled;
  final int? maxLength;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onEditingComplete;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;
  final bool autocorrect;
  final bool enableSuggestions;
  final int? maxLines;

  @override
  State<PasswordTextField> createState() => _PasswordTextFieldState();
}

class _PasswordTextFieldState extends State<PasswordTextField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final hide = widget.obscureText && _hidden;
    return TextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      decoration: _withEye(widget.decoration, widget.obscureText, _hidden, () => setState(() => _hidden = !_hidden)),
      obscureText: hide,
      maxLines: widget.obscureText ? 1 : widget.maxLines,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      style: widget.style,
      textAlign: widget.textAlign,
      autofocus: widget.autofocus,
      readOnly: widget.readOnly,
      enabled: widget.enabled,
      maxLength: widget.maxLength,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      onEditingComplete: widget.onEditingComplete,
      inputFormatters: widget.inputFormatters,
      autofillHints: widget.autofillHints,
      autocorrect: widget.obscureText ? false : widget.autocorrect,
      enableSuggestions: widget.obscureText ? false : widget.enableSuggestions,
    );
  }
}

/// Variante formulaire ([TextFormField]) avec le même œil.
class PasswordFormField extends StatefulWidget {
  const PasswordFormField({
    super.key,
    this.controller,
    this.initialValue,
    this.focusNode,
    this.decoration,
    this.obscureText = true,
    this.keyboardType,
    this.textInputAction,
    this.autofocus = false,
    this.enabled,
    this.validator,
    this.onSaved,
    this.onChanged,
    this.onFieldSubmitted,
    this.autofillHints,
    this.inputFormatters,
  });

  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final InputDecoration? decoration;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool autofocus;
  final bool? enabled;
  final FormFieldValidator<String>? validator;
  final FormFieldSetter<String>? onSaved;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<PasswordFormField> createState() => _PasswordFormFieldState();
}

class _PasswordFormFieldState extends State<PasswordFormField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: widget.controller,
        initialValue: widget.initialValue,
        focusNode: widget.focusNode,
        decoration: _withEye(widget.decoration, widget.obscureText, _hidden, () => setState(() => _hidden = !_hidden)),
        obscureText: widget.obscureText && _hidden,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        autofocus: widget.autofocus,
        enabled: widget.enabled,
        validator: widget.validator,
        onSaved: widget.onSaved,
        onChanged: widget.onChanged,
        onFieldSubmitted: widget.onFieldSubmitted,
        autofillHints: widget.autofillHints,
        inputFormatters: widget.inputFormatters,
        autocorrect: false,
        enableSuggestions: false,
      );
}
