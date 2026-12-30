import pathlib
m = pathlib.Path('android/app/src/main/AndroidManifest.xml')
t = m.read_text()
perm = ''.join(f'<uses-permission android:name="android.permission.{p}"/>\n' for p in ['POST_NOTIFICATIONS','RECEIVE_BOOT_COMPLETED'])
pkg = 'com.dexterous.flutterlocalnotifications.'
rec = f'''<receiver android:exported="false" android:name="{pkg}ScheduledNotificationReceiver"/>
<receiver android:exported="false" android:name="{pkg}ScheduledNotificationBootReceiver">
<intent-filter><action android:name="android.intent.action.BOOT_COMPLETED"/>
<action android:name="android.intent.action.MY_PACKAGE_REPLACED"/></intent-filter></receiver>
'''
t = t.replace('<application', perm + '<application', 1).replace('</application>', rec + '</application>')
m.write_text(t)
g = pathlib.Path('android/app/build.gradle.kts')
g.write_text(g.read_text() + '''
android { compileOptions { isCoreLibraryDesugaringEnabled = true } }
dependencies { coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4") }
''')
