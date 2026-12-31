import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, existsSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const mobileRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (rel) => readFileSync(path.join(mobileRoot, rel), 'utf8')

const dartSrc = read('lib/api/sound.dart')
const settingsSrc = read('lib/pages/settings_page.dart')
const ktSrc = read('android/app/src/main/kotlin/com/customservice/custom_service_app/NotifySoundPlayer.kt')
const mainKtSrc = read('android/app/src/main/kotlin/com/customservice/custom_service_app/MainActivity.kt')
const swiftSrc = read('ios/Runner/AppDelegate.swift')
const pubspecSrc = read('pubspec.yaml')

test('Dart / Android / iOS 三端 MethodChannel 名称与方法名一致', () => {
  const ch = dartSrc.match(/_channelName\s*=\s*'([^']+)'/)?.[1]
  assert.ok(ch, 'Dart 需定义 _channelName')
  assert.ok(ktSrc.includes(`"${ch}"`), `Android 通道名需为 ${ch}`)
  assert.ok(swiftSrc.includes(`name: "${ch}"`), `iOS 通道名需为 ${ch}`)

  for (const method of ['play', 'stop', 'mediaVolume']) {
    assert.ok(dartSrc.includes(`'${method}'`), `Dart 需调用 ${method}`)
    assert.ok(ktSrc.includes(`"${method}"`), `Android 需处理 ${method}`)
    assert.ok(swiftSrc.includes(`case "${method}"`), `iOS 需处理 ${method}`)
  }
})

test('Dart 通过 rootBundle 读取音频字节并传 bytes+name 给原生，双端原生各自落盘缓存后播放', () => {
  assert.match(dartSrc, /rootBundle\.load\(assetPath\)/)
  assert.match(dartSrc, /'bytes': bytes/)
  assert.match(dartSrc, /'name': asset\.split\('\/'\)\.last/)
  assert.ok(ktSrc.includes('call.argument<ByteArray>("bytes")'))
  assert.ok(ktSrc.includes('setDataSource(file.absolutePath)'))
  assert.ok(swiftSrc.includes('as? FlutterStandardTypedData'))
  assert.ok(swiftSrc.includes('AVAudioPlayer(contentsOf: url)'))
})

test('Dart 引用的每个音色 asset 都真实存在于 mobile_app/assets 且声明在 pubspec.yaml', () => {
  const assets = [...dartSrc.matchAll(/['"](?:assets\/)?sounds\/([^'"]+)['"]/g)].map((m) => m[1])
  assert.ok(assets.length >= 7, '需包含 6 个 wav + 1 个来电 mp3')
  for (const f of assets) {
    const full = path.join(mobileRoot, 'assets/sounds', f)
    assert.ok(existsSync(full), `音频文件不存在: ${full}`)
  }
  assert.match(pubspecSrc, /-\s+assets\/sounds\//)
})

test('不再依赖 audioplayers 第三方音频插件', () => {
  assert.doesNotMatch(pubspecSrc, /^\s*audioplayers\s*:/m)
  assert.doesNotMatch(dartSrc, /package:audioplayers/)
})

test('Android 原生播放器显式设置 AudioAttributes、调用 p.start() 且不先 reset 后 setDataSource', () => {
  assert.match(ktSrc, /setAudioAttributes\(/)
  assert.match(ktSrc, /prepareAsync\(\)/)
  assert.match(ktSrc, /p\.start\(\)/)
  assert.doesNotMatch(ktSrc, /import android\.media\.AudioManager.*STREAM_VOICE_CALL/s)
  assert.ok(mainKtSrc.includes('notifySoundPlayer.register(flutterEngine)'))
  assert.ok(mainKtSrc.includes('notifySoundPlayer.dispose()'))
})

test('iOS 原生播放器使用 AVAudioPlayer 并在播放前 setActive(true) 激活 .playback 会话', () => {
  assert.match(swiftSrc, /AVAudioPlayer\(contentsOf:/)
  assert.match(swiftSrc, /setCategory\(\.playback/)
  assert.match(swiftSrc, /setActive\(true\)/)
  assert.match(swiftSrc, /player\.play\(\)/)
})

test('设置页试听走 preview 模式，不再吞掉连续点击或静音提示', () => {
  assert.match(settingsSrc, /playSound\(value,\s*preview:\s*true\)/)
  assert.match(settingsSrc, /onPressed:\s*\(\)\s*=>\s*_preview\(value\)/)
  assert.doesNotMatch(settingsSrc, /onPressed:\s*\(\)\s*=>\s*playSound\(value\)/)
})
