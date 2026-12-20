import 'package:flutter/widgets.dart';
import 'package:flutter_servo/android_servo_preview.dart';

void main() => runApp(
  const Directionality(
    textDirection: TextDirection.ltr,
    child: SafeArea(
      child: AndroidServoPreview(
        html: '''
<!doctype html>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
body {background:#102732;color:#eff8fb;font:20px sans-serif;margin:10vw}
button {background:#72ddd1;color:#102732;font:inherit;padding:16px;border:0}
</style>
<h1>Servo on Android</h1>
<p id="size"></p>
<button onclick="this.textContent='Taps: '+(++count)">Taps: 0</button>
<script>
let count=0;
function measure() {
  document.getElementById('size').textContent=innerWidth+' x '+innerHeight+' CSS pixels';
}
window.onresize=measure;
measure();
</script>
''',
      ),
    ),
  ),
);
