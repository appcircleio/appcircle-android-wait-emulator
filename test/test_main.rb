# frozen_string_literal: true

# Unit tests for main.rb.
# Run with: ruby test/test_main.rb

require 'coverage'
Coverage.start(lines: true)

require 'rspec/autorun'
require 'open3'
require 'stringio'
require 'tmpdir'
require 'fileutils'
require 'rbconfig'

MAIN_RB = File.expand_path('../main.rb', __dir__)
require MAIN_RB

# Prints one line per example, grouped by describe/context, plus a summary.
class ReadableFormatter
  RSpec::Core::Formatters.register self, :example_group_started, :example_group_finished,
                                   :example_passed, :example_failed, :example_pending,
                                   :dump_failures, :dump_summary

  def initialize(output)
    @output = output
    @depth = 0
  end

  def example_group_started(notification)
    @output.puts if @depth.zero?
    @output.puts "#{indent}#{notification.group.description}"
    @depth += 1
  end

  def example_group_finished(_notification)
    @depth -= 1
  end

  def example_passed(notification)
    @output.puts "#{indent}[PASS] #{notification.example.description}"
  end

  def example_failed(notification)
    @output.puts "#{indent}[FAIL] #{notification.example.description}"
  end

  def example_pending(notification)
    @output.puts "#{indent}[SKIP] #{notification.example.description}"
  end

  def dump_failures(notification)
    return if notification.failed_examples.empty?

    @output.puts "\nFailures:"
    notification.failed_examples.each_with_index do |example, index|
      @output.puts "\n  #{index + 1}) #{example.full_description}"
      @output.puts "     #{example.exception.class}: #{example.exception.message}".gsub("\n", "\n     ")
      location = example.exception.backtrace&.find { |l| l.include?(__dir__) || l.include?(MAIN_RB) }
      @output.puts "     # #{location}" if location
    end
  end

  def dump_summary(summary)
    @output.puts "\n#{summary.example_count} examples, #{summary.failure_count} failures, " \
                 "#{summary.pending_count} pending (#{summary.formatted_duration})"
  end

  private

  def indent
    '  ' * @depth
  end
end

RSpec.configure do |config|
  config.formatter = ReadableFormatter
  config.color = false
end

# Replaces the backtick call inside main.rb so no real command is executed.
# $CHILD_STATUS is set by running `true` or `false`, which are not part of the
# Android toolchain. Returns an array of every command seen.
def stub_backtick(output: '', success: true)
  commands = []
  allow(self).to receive(:`) do |command|
    commands << command
    Kernel.system(success ? 'true' : 'false')
    output.respond_to?(:call) ? output.call(command) : output
  end
  commands
end

RSpec.describe 'main.rb' do
  around do |example|
    saved_env = ENV.to_h
    example.run
  ensure
    ENV.replace(saved_env)
  end

  # Never sleep for real.
  before { allow(self).to receive(:sleep) }

  describe '#get_env_variable' do
    it 'returns the value when the variable is set' do
      ENV['AC_TEST_KEY'] = 'value'
      expect(get_env_variable('AC_TEST_KEY')).to eq('value')
    end

    it 'returns nil when the variable is missing' do
      ENV.delete('AC_TEST_KEY')
      expect(get_env_variable('AC_TEST_KEY')).to be_nil
    end

    it 'returns nil when the variable is empty' do
      ENV['AC_TEST_KEY'] = ''
      expect(get_env_variable('AC_TEST_KEY')).to be_nil
    end
  end

  describe '#run_command' do
    it 'prints and executes the command, returning its output' do
      commands = stub_backtick(output: "List of devices attached\n")
      result = nil
      expect { result = run_command('adb devices') }.to output("@@[command] adb devices\n").to_stdout
      expect(commands).to eq(['adb devices'])
      expect(result).to eq("List of devices attached\n")
    end

    it 'passes an empty command through unchanged' do
      commands = stub_backtick
      expect { run_command('') }.to output("@@[command] \n").to_stdout
      expect(commands).to eq([''])
    end

    it 'raises with the command in the message when it fails' do
      stub_backtick(success: false)
      expect { run_command('adb start-server') }
        .to raise_error(RuntimeError, 'Failed to execute - adb start-server')
        .and output.to_stdout
    end
  end

  describe '#list_devices' do
    it 'returns device serials after the header line' do
      commands = stub_backtick(output: "List of devices attached\nemulator-5554\tdevice\nemulator-5556\toffline\n")
      expect { expect(list_devices).to eq(%w[emulator-5554 emulator-5556]) }.to output.to_stdout
      expect(commands).to eq(['adb devices'])
    end

    it 'returns an empty array when only the header is printed' do
      stub_backtick(output: "List of devices attached\n")
      expect { expect(list_devices).to eq([]) }.to output.to_stdout
    end

    it 'returns an empty array for empty output' do
      stub_backtick(output: '')
      expect { expect(list_devices).to eq([]) }.to output.to_stdout
    end

    it 'raises when adb devices fails' do
      stub_backtick(success: false)
      expect { list_devices }.to raise_error(RuntimeError, /adb devices/).and output.to_stdout
    end
  end

  describe '#installed_avd?' do
    before { ENV['ANDROID_HOME'] = '/opt/android-sdk' }

    it 'returns true when the AVD is listed' do
      commands = stub_backtick(output: "Pixel_3a\nPixel_6\n")
      expect { expect(installed_avd?('Pixel_3a')).to be(true) }.to output.to_stdout
      expect(commands).to eq(['/opt/android-sdk/emulator/emulator -list-avds'])
    end

    it 'returns false when the AVD is not listed' do
      stub_backtick(output: "Pixel_6\n")
      expect { expect(installed_avd?('Pixel_3a')).to be(false) }.to output.to_stdout
    end

    it 'returns false for a nil name' do
      stub_backtick(output: "Pixel_3a\n")
      expect { expect(installed_avd?(nil)).to be(false) }.to output.to_stdout
    end

    it 'returns false for an empty name' do
      stub_backtick(output: "Pixel_3a\n")
      expect { expect(installed_avd?('')).to be(false) }.to output.to_stdout
    end

    it 'raises when listing AVDs fails' do
      stub_backtick(success: false)
      expect { installed_avd?('Pixel_3a') }.to raise_error(RuntimeError, /-list-avds/).and output.to_stdout
    end

    it 'aborts without running a command when ANDROID_HOME is missing' do
      ENV.delete('ANDROID_HOME')
      commands = stub_backtick
      expect { installed_avd?('Pixel_3a') }
        .to raise_error(SystemExit) { |e| expect(e.success?).to be(false) }
        .and output(/Missing ANDROID_HOME variable\./).to_stderr
      expect(commands).to be_empty
    end
  end

  describe '#adb_prop_eq?' do
    it 'returns true when the stripped property matches' do
      commands = stub_backtick(output: "1\n")
      expect { expect(adb_prop_eq?('sys.boot_completed', '1')).to be(true) }
        .to output("getprop sys.boot_completed : '1'\n").to_stdout
      expect(commands).to eq(['adb shell getprop sys.boot_completed 2>&1'])
    end

    it 'returns false when the property differs' do
      stub_backtick(output: "0\n")
      expect { expect(adb_prop_eq?('sys.boot_completed', '1')).to be(false) }.to output.to_stdout
    end

    it 'returns false for empty output' do
      stub_backtick(output: '')
      expect { expect(adb_prop_eq?('dev.bootcomplete', '1')).to be(false) }.to output.to_stdout
    end

    it 'returns false when adb reports an error' do
      stub_backtick(output: "error: no devices/emulators found\n", success: false)
      expect { expect(adb_prop_eq?('dev.bootcomplete', '1')).to be(false) }.to output.to_stdout
    end
  end

  describe '#emulator_ready?' do
    def stub_props(values)
      allow(self).to receive(:adb_prop_eq?) { |prop, expected| values[prop] == expected }
    end

    it 'returns true when boot is complete and the boot animation exited' do
      stub_props('dev.bootcomplete' => '1', 'sys.boot_completed' => '1', 'service.bootanim.exit' => '1')
      expect(emulator_ready?).to be(true)
    end

    it 'returns true when the boot animation service is stopped' do
      stub_props('dev.bootcomplete' => '1', 'sys.boot_completed' => '1', 'init.svc.bootanim' => 'stopped')
      expect(emulator_ready?).to be(true)
    end

    it 'returns false when no property is set' do
      stub_props({})
      expect(emulator_ready?).to be(false)
    end

    it 'returns false when sys.boot_completed is not set' do
      stub_props('dev.bootcomplete' => '1')
      expect(emulator_ready?).to be(false)
    end

    it 'returns false when the boot animation is still running' do
      stub_props('dev.bootcomplete' => '1', 'sys.boot_completed' => '1', 'init.svc.bootanim' => 'running')
      expect(emulator_ready?).to be(false)
    end
  end

  describe '#emulator_path' do
    it 'joins ANDROID_HOME with emulator/emulator' do
      ENV['ANDROID_HOME'] = '/opt/android-sdk'
      expect(emulator_path).to eq('/opt/android-sdk/emulator/emulator')
    end

    it 'handles a trailing slash in ANDROID_HOME' do
      ENV['ANDROID_HOME'] = '/opt/android-sdk/'
      expect(emulator_path).to eq('/opt/android-sdk/emulator/emulator')
    end

    it 'aborts when ANDROID_HOME is missing' do
      ENV.delete('ANDROID_HOME')
      expect { emulator_path }
        .to raise_error(SystemExit) { |e| expect(e.success?).to be(false) }
        .and output(/Missing ANDROID_HOME variable\./).to_stderr
    end

    it 'aborts when ANDROID_HOME is empty' do
      ENV['ANDROID_HOME'] = ''
      expect { emulator_path }
        .to raise_error(SystemExit) { |e| expect(e.success?).to be(false) }
        .and output(/Missing ANDROID_HOME variable\./).to_stderr
    end
  end

  describe '#wait_emulator' do
    it 'returns after the first attempt when the emulator is ready' do
      allow(self).to receive(:emulator_ready?).and_return(true)
      expect { wait_emulator }.to output("[I] Attempt #1\n").to_stdout
      expect(self).not_to have_received(:sleep)
    end

    it 'retries with a 10 second cool down until the emulator is ready' do
      allow(self).to receive(:emulator_ready?).and_return(false, false, true)
      expect { wait_emulator }.to output(/Attempt #1.*Waiting 10 seconds.*Attempt #2.*Attempt #3/m).to_stdout
      expect(self).to have_received(:sleep).with(10).twice
    end

    it 'propagates errors raised while checking readiness' do
      allow(self).to receive(:emulator_ready?).and_raise(RuntimeError, 'adb crashed')
      expect { wait_emulator }.to raise_error(RuntimeError, 'adb crashed').and output.to_stdout
    end
  end

  describe '#wait_for_emulator' do
    it 'returns true when the emulator becomes ready in time' do
      allow(self).to receive(:wait_emulator)
      expect(wait_for_emulator('Pixel_3a', 300)).to be(true)
    end

    it 'passes the duration to Timeout' do
      allow(self).to receive(:wait_emulator)
      expect(Timeout).to receive(:timeout).with(42).and_call_original
      wait_for_emulator('Pixel_3a', 42)
    end

    it 'treats a zero duration as no timeout' do
      allow(self).to receive(:wait_emulator)
      expect(wait_for_emulator('Pixel_3a', 0)).to be(true)
    end

    it 'returns false and reports the name when it times out' do
      allow(Timeout).to receive(:timeout).and_raise(Timeout::Error)
      result = nil
      expect { result = wait_for_emulator('Pixel_3a', 1) }
        .to output("(X) Starting Pixel_3a timed out\n").to_stdout
      expect(result).to be(false)
    end
  end

  describe '#start_emulator' do
    before do
      ENV['ANDROID_HOME'] = '/opt/android-sdk'
      allow(self).to receive(:run_command)
      allow(self).to receive(:system).and_return(true)
    end

    it 'starts the adb server and launches the emulator in the background' do
      expect { start_emulator('Pixel_3a', '-no-window -no-audio') }.to output("true\n").to_stdout
      expect(self).to have_received(:run_command).with('adb start-server')
      expect(self).to have_received(:system)
        .with('/opt/android-sdk/emulator/emulator -avd Pixel_3a -no-window -no-audio &')
      expect(self).to have_received(:sleep).with(5)
    end

    it 'composes the command without arguments when they are nil' do
      expect { start_emulator('Pixel_3a', nil) }.to output.to_stdout
      expect(self).to have_received(:system).with('/opt/android-sdk/emulator/emulator -avd Pixel_3a  &')
    end

    it 'propagates a failure to start the adb server' do
      allow(self).to receive(:run_command).and_raise(RuntimeError, 'Failed to execute - adb start-server')
      expect { start_emulator('Pixel_3a', '') }.to raise_error(RuntimeError, /adb start-server/)
      expect(self).not_to have_received(:system)
    end

    it 'aborts when ANDROID_HOME is missing' do
      ENV.delete('ANDROID_HOME')
      expect { start_emulator('Pixel_3a', '') }
        .to raise_error(SystemExit) { |e| expect(e.success?).to be(false) }
        .and output(/Missing ANDROID_HOME variable\./).to_stderr
      expect(self).not_to have_received(:system)
    end
  end

  describe '#start_and_wait_for_emulator' do
    before do
      allow(self).to receive(:start_emulator)
    end

    it 'starts the emulator and returns true when it is ready' do
      allow(self).to receive(:installed_avd?).with('Pixel_3a').and_return(true)
      allow(self).to receive(:wait_for_emulator).with('Pixel_3a', 300).and_return(true)
      result = nil
      expect { result = start_and_wait_for_emulator('Pixel_3a', '-no-window', 300) }
        .to output("[I] Emulator Pixel_3a is ready\n").to_stdout
      expect(result).to be(true)
      expect(self).to have_received(:start_emulator).with('Pixel_3a', '-no-window')
    end

    it 'returns false when the emulator does not boot in time' do
      allow(self).to receive(:installed_avd?).and_return(true)
      allow(self).to receive(:wait_for_emulator).and_return(false)
      result = nil
      expect { result = start_and_wait_for_emulator('Pixel_3a', nil, 1) }.not_to output.to_stdout
      expect(result).to be(false)
    end

    it 'returns false without starting anything when the AVD is not installed' do
      allow(self).to receive(:installed_avd?).and_return(false)
      result = nil
      expect { result = start_and_wait_for_emulator('Missing_AVD', nil, 300) }
        .to output("(X) Emulator 'Missing_AVD' not found\n").to_stdout
      expect(result).to be(false)
      expect(self).not_to have_received(:start_emulator)
    end

    it 'returns false for an empty name' do
      allow(self).to receive(:installed_avd?).with('').and_return(false)
      expect { expect(start_and_wait_for_emulator('', nil, 300)).to be(false) }.to output.to_stdout
    end
  end

  describe '#install_apk' do
    let(:tmpdir) { Dir.mktmpdir }
    after { FileUtils.rm_rf(tmpdir) }

    before { allow(self).to receive(:run_command) }

    it 'installs the APK when the path exists' do
      apk = File.join(tmpdir, 'app-signed.apk')
      File.write(apk, '')
      ENV['AC_SIGNED_APK_PATH'] = apk
      expect { install_apk }.to output("Installing APK file: #{apk}\n").to_stdout
      expect(self).to have_received(:run_command).with("adb install #{apk}")
    end

    it 'does nothing when AC_SIGNED_APK_PATH is missing' do
      ENV.delete('AC_SIGNED_APK_PATH')
      expect { expect(install_apk).to be_nil }.not_to output.to_stdout
      expect(self).not_to have_received(:run_command)
    end

    it 'does nothing when AC_SIGNED_APK_PATH is empty' do
      ENV['AC_SIGNED_APK_PATH'] = ''
      expect { expect(install_apk).to be_nil }.not_to output.to_stdout
      expect(self).not_to have_received(:run_command)
    end

    it 'does nothing when the APK file does not exist' do
      ENV['AC_SIGNED_APK_PATH'] = File.join(tmpdir, 'missing.apk')
      expect { install_apk }.not_to output.to_stdout
      expect(self).not_to have_received(:run_command)
    end

    it 'propagates a failed adb install' do
      apk = File.join(tmpdir, 'app-signed.apk')
      File.write(apk, '')
      ENV['AC_SIGNED_APK_PATH'] = apk
      allow(self).to receive(:run_command).and_raise(RuntimeError, "Failed to execute - adb install #{apk}")
      expect { install_apk }.to raise_error(RuntimeError, /adb install/).and output.to_stdout
    end
  end

  # main.rb declares no required inputs. ANDROID_HOME is the only variable the
  # script cannot run without, and it is checked before any command executes.
  describe 'script environment validation' do
    let(:tmpdir) { Dir.mktmpdir }
    after { FileUtils.rm_rf(tmpdir) }

    def run_main(env)
      Open3.capture3(env, "#{RbConfig.ruby} #{MAIN_RB}", chdir: tmpdir)
    end

    it 'aborts when ANDROID_HOME is missing' do
      _stdout, stderr, status = run_main('ANDROID_HOME' => nil)
      expect(status.success?).to be(false)
      expect(stderr).to include('Missing ANDROID_HOME variable.')
    end

    it 'aborts when ANDROID_HOME is empty' do
      _stdout, stderr, status = run_main('ANDROID_HOME' => '')
      expect(status.success?).to be(false)
      expect(stderr).to include('Missing ANDROID_HOME variable.')
    end

    # A fake emulator script in tmpdir stands in for the SDK, so the real
    # toolchain never runs. The script exits before reaching adb.
    it 'exits 1 when AC_TEST_DEVICE is not an installed AVD' do
      emulator = File.join(tmpdir, 'emulator', 'emulator')
      FileUtils.mkdir_p(File.dirname(emulator))
      File.write(emulator, "#!/bin/sh\necho Other_AVD\n")
      File.chmod(0o755, emulator)

      stdout, _stderr, status = run_main('ANDROID_HOME' => tmpdir, 'AC_TEST_DEVICE' => 'Pixel_3a')
      expect(status.exitstatus).to eq(1)
      expect(stdout).to include("@@[command] #{emulator} -list-avds")
      expect(stdout).to include("(X) Emulator 'Pixel_3a' not found")
    end

    it 'falls back to Pixel_3a when AC_TEST_DEVICE is empty' do
      emulator = File.join(tmpdir, 'emulator', 'emulator')
      FileUtils.mkdir_p(File.dirname(emulator))
      File.write(emulator, "#!/bin/sh\necho Other_AVD\n")
      File.chmod(0o755, emulator)

      stdout, _stderr, status = run_main('ANDROID_HOME' => tmpdir, 'AC_TEST_DEVICE' => '')
      expect(status.exitstatus).to eq(1)
      expect(stdout).to include("(X) Emulator 'Pixel_3a' not found")
    end
  end
end

# Print the coverage report after all examples have run.
RSpec.configure do |config|
  config.after(:suite) do
    lines = Coverage.result.fetch(MAIN_RB, {})[:lines] || []
    relevant = lines.compact
    covered = relevant.count(&:positive?)
    percent = relevant.empty? ? 0.0 : (covered * 100.0 / relevant.size)
    puts "\nCoverage report"
    puts format('  main.rb: %<covered>d / %<total>d lines (%<percent>.1f%%)',
                covered: covered, total: relevant.size, percent: percent)
    puts '  (top-level script body is exercised via subprocess and is not counted here)'
  end
end
