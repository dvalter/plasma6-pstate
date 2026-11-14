import QtQuick
import QtTest

import '../gr.ictpro.jsalatas.plasma.pstate/contents/code/utils.js' as Utils

TestCase {
    name: "Utils"

    function test_format_value() {
        compare(Utils.format_value('cpu_min_perf', '20'), '20%')
        compare(Utils.format_value('cpu_min_perf', ''), '')
        compare(Utils.format_value('cpu_min_perf', undefined), '')
        compare(Utils.format_value('gpu_min_limit', '300.4'), '300')
        compare(Utils.format_value('battery_remaining_time', 5400), '1:30')
        compare(Utils.format_value('battery_remaining_time', 1800), '0:30')
        compare(Utils.format_value('battery_remaining_time', 0), '')
        compare(Utils.format_value('battery_remaining_time', undefined), '')
        compare(Utils.format_value('intel_tcc_cur_state', '10'), '-10 °C')
        compare(Utils.format_value('intel_tcc_cur_state', '0'), '0 °C')
        compare(Utils.format_value('intel_tcc_cur_state', undefined), '')
        compare(Utils.format_value('nvidia_runtime_status', 'suspended'), 'suspended')
        compare(Utils.format_value('nvidia_runtime_status', undefined), '')
        compare(Utils.format_value('fan_speeds', '2100 0 1800'), '2100 RPM | 0 RPM | 1800 RPM')
        compare(Utils.format_value('fan_speeds', undefined), '')
    }

    function test_sensors_text() {
        var values = {'cpu_cur_load': 12.6, 'cpu_cur_freq': undefined, 'gpu_cur_freq': '450'}
        compare(Utils.sensors_text(['cpu_cur_load', 'cpu_cur_freq', 'gpu_cur_freq'], values), '13% | 450 MHz')
        compare(Utils.sensors_text(['cpu_cur_freq'], values), '')
    }

    function test_available_items() {
        var radio = {'type': 'radio', 'sensor': 'cpu_governor', 'available': 'cpu_available_governors',
                     'items': [{'sensor_value': 'performance'}, {'sensor_value': 'powersave'},
                               {'sensor_value': 'schedutil'}]}
        compare(Utils.available_items(radio, {}).length, 3, 'all until the available ones are read')
        compare(Utils.available_items(radio, {'cpu_available_governors': 'performance powersave'}),
                [{'sensor_value': 'performance'}, {'sensor_value': 'powersave'}])
        compare(Utils.available_items({'items': radio.items}, {'cpu_available_governors': 'powersave'}).length, 3)
    }

    function test_available_items_from_values() {
        var combobox = {'type': 'combobox', 'sensor': 'cpufreq_scaling_min_freq',
                        'available': 'cpu_available_frequencies'}
        compare(Utils.available_items(combobox, {}), [])
        compare(Utils.available_items(combobox, {'cpu_available_frequencies': '3600000 2200000 '}),
                [{'text': '3600 MHz', 'sensor_value': '3600000'},
                 {'text': '2200 MHz', 'sensor_value': '2200000'}])
    }

    function test_has_value() {
        var values = {'cpu_min_perf': '20', 'cpu_governor': 'powersave'}
        verify(Utils.has_value({'type': 'slider', 'sensor': 'cpu_min_perf'}, values))
        verify(!Utils.has_value({'type': 'slider', 'sensor': 'gpu_min_freq'}, values))
        verify(Utils.has_value({'type': 'radio', 'sensor': 'cpu_governor', 'items': [{'sensor_value': 'performance'}]}, values))
        verify(!Utils.has_value({'type': 'combobox', 'sensor': 'powermizer', 'items': [{'sensor_value': '0'}]}, values))
        verify(Utils.has_value({'type': 'header', 'items': [
            {'type': 'group', 'items': [{'type': 'slider', 'sensor': 'gpu_min_freq'}]},
            {'type': 'group', 'items': [{'type': 'slider', 'sensor': 'cpu_min_perf'}]}]}, values))
        verify(!Utils.has_value({'type': 'header', 'items': [
            {'type': 'group', 'items': [{'type': 'slider', 'sensor': 'gpu_min_freq'}]},
            {'type': 'switch', 'sensor': 'lg_fan_mode'}]}, values))
    }
}
