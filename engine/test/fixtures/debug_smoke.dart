import 'dart:async';

Future<void> main() async {
  var answer = 40;
  answer += 2;
  print('answer=$answer');
  await Future<void>.delayed(const Duration(seconds: 8));
}
