import 'dart:convert';
import 'dart:typed_data';

// Solid blue RGB, 60 x 23 (the same aspect ratio as a 2400 x 920 promo).
Uint8List solidPng() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAADwAAAAXCAIAAADY9bvQAAAANElEQVR4nO3OAQ0A'
  'MAgDMExh7uKu7TI+SJMKaPW549T3gXQwaWnpANLS0gGkpaUDSEtvSz/w/6/+Vm84'
  'VAAAAABJRU5ErkJggg==',
);
