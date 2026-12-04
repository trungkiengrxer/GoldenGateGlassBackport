#!/bin/zsh
# The host and client transport must not own any particular recording app.
set -eu
here=${0:A:h}
if grep -rniE 'voice[[:space:]]*memo|voicememo|RCActivity|StopRecording' $here/../Sources $here/../Bridge $here/../ClientKit; then
    print 'FAIL genericHost.noAppSpecificRecordingCode'
    exit 1
fi
print 'OK   genericHost.noAppSpecificRecordingCode'
if grep -rnE 'WorkflowKit|LinkServices|WFLinkActionWorkflowRunnerClient' $here/../Sources $here/../Bridge; then
    print 'FAIL genericHost.noWorkflowStop'
    exit 1
fi
print 'OK   genericHost.noWorkflowStop'
