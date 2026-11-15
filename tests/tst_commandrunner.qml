import QtQuick
import QtTest

import '../gr.ictpro.jsalatas.plasma.pstate/contents/ui'

TestCase {
    name: "CommandRunner"

    CommandRunner {
        id: runner
    }

    // Runs count commands at once and returns their outputs once all finished
    function runAll(count) {
        var outputs = []
        for(var i = 0; i < count; i++) {
            let n = i
            runner.run('echo ' + n + '-$(date +%N)', (code, stdout) => outputs[n] = stdout.trim())
        }
        tryVerify(() => outputs.filter(output => output !== undefined).length == count, 20000)
        // Until the dataengine removed the finished sources
        tryVerify(() => runner.busy.size == 0, 5000)
        return outputs
    }

    function test_runs_again() {
        var first = runAll(1)[0]
        var second = runAll(1)[0]
        verify(first != second, 'not answered from the cache: ' + first)
    }

    function test_source_names_are_reused() {
        runAll(300)
        var keys = Object.keys(runner.data).length
        for(var round = 0; round < 3; round++) {
            var outputs = runAll(300)
            outputs.forEach((output, n) => verify(output.startsWith(n + '-'), output))
        }
        compare(Object.keys(runner.data).length, keys, 'no new source names')
    }
}
