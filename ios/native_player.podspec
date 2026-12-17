#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint native_player.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'native_player'
  s.version          = '0.3.0'
  s.summary          = 'A video player on AVPlayer with picture-in-picture and background playback.'
  s.description      = <<-DESC
A Flutter video player backed by AVPlayer, with seamless picture-in-picture and
background playback that can be switched on and off.
                       DESC
  s.homepage         = 'https://github.com/roziboyevdev/native_player'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = { 'roziboyevdev' => 'https://github.com/roziboyevdev' }
  s.source           = { :path => '.' }
  s.source_files = 'native_player/Sources/native_player/**/*.swift'
  s.resource_bundles = {'native_player_privacy' => ['native_player/Sources/native_player/PrivacyInfo.xcprivacy']}
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
