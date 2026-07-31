function localTrackBank = bind_platform_local_track(localTrackBank, ...
    sensorId, localTrackId, platformTrackId, decision)
%BIND_PLATFORM_LOCAL_TRACK 将传感器局部航迹立即绑定到平台航迹。
if nargin < 5 || isempty(decision)
    decision = '新建平台航迹并立即绑定';
end
if isempty(localTrackBank) || ~isfinite(localTrackId) || ...
        localTrackId <= 0 || ~isfinite(platformTrackId) || ...
        platformTrackId <= 0
    return;
end
entryIndex = find([localTrackBank.sensorId] == sensorId & ...
    [localTrackBank.localTrackId] == localTrackId, 1, 'first');
if isempty(entryIndex)
    return;
end
localTrackBank(entryIndex).ownerPlatformTrackId = platformTrackId;
localTrackBank(entryIndex).pendingPlatformTrackId = 0;
localTrackBank(entryIndex).pendingAssociationCount = 0;
localTrackBank(entryIndex).bindingFailureCount = 0;
localTrackBank(entryIndex).lastDecision = decision;
end
