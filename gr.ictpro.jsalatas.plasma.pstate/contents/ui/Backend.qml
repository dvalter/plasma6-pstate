/*
 *   Copyright 2018 John Salatas <jsalatas@ictpro.gr>
 *
 *   This program is free software; you can redistribute it and/or modify
 *   it under the terms of the GNU Library General Public License as
 *   published by the Free Software Foundation; either version 2 or
 *   (at your option) any later version.
 *
 *   This program is distributed in the hope that it will be useful,
 *   but WITHOUT ANY WARRANTY; without even the implied warranty of
 *   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *   GNU General Public License for more details
 *
 *   You should have received a copy of the GNU Library General Public
 *   License along with this program; if not, write to the
 *   Free Software Foundation, Inc.,
 *   51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
 */

import QtQuick

import org.kde.plasma.plasma5support as P5Support
import org.kde.ksysguard.sensors as Sensors

import '../code/utils.js' as Utils

// Reads the sensors and settings and changes the settings
Item {
    id: backend

    // The current value of every sensor and setting by name. It is replaced
    // rather than modified, so that bindings using it update.
    property var values: ({})
    // The settings being changed, by name
    property var pending: ({})

    property bool useSudoForReading: true
    property string scriptPath: decodeURIComponent(Qt.resolvedUrl('../code/set_prefs.sh').toString().replace(/^file:\/\//, ''))
    readonly property string readCommand: scriptPath + ' -read-all'

    function setValues(changes) {
        // Replacing values updates everything bound to it, so only do that
        // when something changed. Mostly, the settings read are the same.
        if(Object.keys(changes).some(name => values[name] !== changes[name])) {
            values = Object.assign({}, values, changes)
        }
    }

    function setValue(name, value) {
        var changes = {}
        changes[name] = value
        setValues(changes)
    }

    function valuesText(names) {
        return Utils.sensors_text(names, values)
    }

    function changeSetting(name, value) {
        value = String(value)
        if(value == values[name]) {
            return
        }
        // Show the new value right away; it is read back once written
        setValue(name, value)
        var newPending = Object.assign({}, pending)
        newPending[name] = value
        pending = newPending
        changes++

        var command = 'sudo ' + scriptPath + ' -' + name.replace(/_/g, '-') + ' ' + value
        runner.run(command, (exitCode, stdout, stderr) => {
            if(exitCode > 0) {
                console.warn('Changing ' + name + ' failed: ' + stderr)
            }
            settingWritten(name)
        })
    }

    function settingWritten(name) {
        var newPending = Object.assign({}, pending)
        delete newPending[name]
        pending = newPending
        changes++
        read()
        if(name in readOnceAfterChanging) {
            readOnce(readOnceAfterChanging[name])
        }
    }

    // Some settings aren't polled, but only read when the widget starts and
    // after changing them: reading the Nvidia PowerMizer mode wakes up the
    // GPU, and the Dell thermal mode and the energy performance bias need
    // root, where sudo would run every two seconds. The PowerMizer mode
    // talks to the user's X server, so it is read without sudo.
    readonly property var readOnceAfterChanging: ({
        'powermizer': '-read-powermizer',
        'thermal_mode': '-read-privileged',
        'energy_perf': '-read-privileged'
    })

    function readOnce(option) {
        var sudo = option == '-read-privileged'
        if(sudo && !useSudoForReading) {
            return
        }
        runner.run((sudo ? 'sudo ' : '') + scriptPath + ' ' + option, (exitCode, stdout, stderr) => {
            if(exitCode > 0) {
                console.warn('Reading the settings with ' + option + ' failed: ' + stderr)
                return
            }
            // A change started meanwhile is read again once written
            var read = JSON.parse(stdout)
            for(var name in pending) {
                delete read[name]
            }
            setValues(read)
        })
    }

    Component.onCompleted: {
        readOnce('-read-powermizer')
        readOnce('-read-privileged')
    }

    onUseSudoForReadingChanged: readOnce('-read-privileged')

    // Counts the settings changes started and finished. A read that ran
    // while a setting was being changed may return its old value, so its
    // result is dropped.
    property int changes: 0
    property bool reading: false

    function read() {
        if(reading) {
            return
        }
        reading = true
        var changesAtStart = changes
        runner.run(readCommand, (exitCode, stdout, stderr) => {
            reading = false
            if(Object.keys(pending).length > 0) {
                // Read again once the changes are written
            } else if(changesAtStart != changes) {
                read()
            } else if(exitCode > 0) {
                console.warn('Reading the settings failed: ' + stderr)
            } else {
                setValues(JSON.parse(stdout))
            }
        })
    }

    // The systemmonitor dataengine is gone in Plasma 6, use ksystemstats sensors instead
    component SystemSensor: Sensors.Sensor {
        property string modelKey
        updateRateLimit: 2000
        onValueChanged: setValue(modelKey, value)
    }

    SystemSensor { sensorId: 'cpu/all/averageFrequency'; modelKey: 'cpu_cur_freq' }
    SystemSensor { sensorId: 'cpu/all/usage'; modelKey: 'cpu_cur_load' }
    SystemSensor { sensorId: 'cpu/all/maximumTemperature'; modelKey: 'package_temp' }

    P5Support.DataSource {
        id: powermanagementDS
        engine: "powermanagement"
        connectedSources: ['Battery']
        onDataChanged: {
            var battery = powermanagementDS.data["Battery"]
            if(battery) {
                setValues({
                    'battery_remaining_time': Number(battery["Remaining msec"]) / 1000,
                    'battery_percentage': battery["Percent"]
                })
            }
        }
        interval: 2000
    }

    CommandRunner {
        id: runner
    }

    Timer {
        interval: 2000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: read()
    }

}
