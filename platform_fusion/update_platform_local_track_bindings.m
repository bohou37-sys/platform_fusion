function [localTrackBank, decision] = ...
    update_platform_local_track_bindings(localTrackBank, measurements, ...
    assignedTrackId, platformTrackBank, config)
%UPDATE_PLATFORM_LOCAL_TRACK_BINDINGS 根据本帧最终分配维护局部-平台绑定。
decision = repmat({''}, 1, numel(measurements));
if isempty(localTrackBank) || isempty(measurements)
    return;
end
bindingConfirmCount = max(1, round(config_value(config, ...
    'localTrackBindingConfirmCount', 2)));
validPlatformId = zeros(1, 0);
if ~isempty(platformTrackBank)
    validPlatformId = [platformTrackBank.trackId];
end
for measurementIndex = 1:numel(measurements)
    measurement = measurements(measurementIndex);
    entryIndex = find_entry(localTrackBank, measurement.sensorId, ...
        measurement.trackId);
    if entryIndex == 0
        continue;
    end
    entry = localTrackBank(entryIndex);
    if ~is_full_position_measurement(measurement)
        entry.pendingPlatformTrackId = 0;
        entry.pendingAssociationCount = 0;
        entry.bindingFailureCount = 0;
        entry.lastDecision = '纯角度仅参与MDA更新，不建立平台绑定';
        decision{measurementIndex} = entry.lastDecision;
        localTrackBank(entryIndex) = entry;
        continue;
    end
    if entry.ownerPlatformTrackId > 0 && ...
            ~ismember(entry.ownerPlatformTrackId, validPlatformId)
        entry.ownerPlatformTrackId = 0;
        entry.pendingPlatformTrackId = 0;
        entry.pendingAssociationCount = 0;
        entry.bindingFailureCount = 0;
    end
    assignedId = 0;
    if measurementIndex <= numel(assignedTrackId)
        assignedId = assignedTrackId(measurementIndex);
    end
    if assignedId > 0
        if entry.ownerPlatformTrackId == assignedId
            entry.bindingFailureCount = 0;
            entry.lastDecision = '确定绑定，直接分配';
        elseif entry.ownerPlatformTrackId == 0
            if entry.pendingPlatformTrackId == assignedId
                entry.pendingAssociationCount = ...
                    entry.pendingAssociationCount + 1;
            else
                entry.pendingPlatformTrackId = assignedId;
                entry.pendingAssociationCount = 1;
            end
            if entry.pendingAssociationCount >= bindingConfirmCount
                entry.ownerPlatformTrackId = assignedId;
                entry.pendingPlatformTrackId = 0;
                entry.pendingAssociationCount = 0;
                entry.bindingFailureCount = 0;
                entry.lastDecision = '连续关联成功，建立绑定';
            else
                entry.lastDecision = '等待连续关联确认';
            end
        end
    elseif isempty(entry.lastDecision)
        entry.lastDecision = '本点未关联';
    end
    decision{measurementIndex} = entry.lastDecision;
    localTrackBank(entryIndex) = entry;
end
end

function tf = is_full_position_measurement(measurement)
tf = isstruct(measurement) && isfield(measurement, 'kind') && ...
    any(strcmp(measurement.kind, {'radar4d', 'range_az_el3d', ...
    'position3d', 'geodetic3d', 'state6d'}));
end

function index = find_entry(bank, sensorId, localTrackId)
index = 0;
if isempty(bank) || ~isfinite(localTrackId) || localTrackId <= 0
    return;
end
candidate = find([bank.sensorId] == sensorId & ...
    [bank.localTrackId] == localTrackId, 1, 'first');
if ~isempty(candidate)
    index = candidate;
end
end

function value = config_value(config, fieldName, defaultValue)
if isstruct(config) && isfield(config, fieldName) && ...
        ~isempty(config.(fieldName))
    value = config.(fieldName);
else
    value = defaultValue;
end
end
