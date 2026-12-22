import 'package:flutter/material.dart' show DefaultMaterialLocalizations;

/// `12,408`.
String formatCount(int count) =>
    const DefaultMaterialLocalizations().formatDecimal(count);

/// `1 photo`, `810 photos`.
String countOf(int count, String noun) =>
    '${formatCount(count)} $noun${count == 1 ? '' : 's'}';
