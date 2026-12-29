Pod::Spec.new do |s|
  s.name = 'flutter_servo'
  s.version = '0.4.0'
  s.summary = 'Servo WebView for Flutter.'
  s.homepage = 'https://github.com/richyo-codes/flutter_servo'
  s.license = { :type => 'MIT', :file => '../LICENSE' }
  s.author = 'Richard Young'
  s.source = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'FlutterMacOS'
  s.platform = :osx, '10.15'
  s.frameworks = 'CoreVideo', 'Accelerate', 'FlutterMacOS'
  s.requires_arc = true
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'HEADER_SEARCH_PATHS' => '"${PODS_TARGET_SRCROOT}/../native"'
  }
end
