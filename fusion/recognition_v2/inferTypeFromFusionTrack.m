function modelOutput = inferTypeFromFusionTrack(fusionTrack, rcsSequence)
% inferTypeFromFusionTrack
% Placeholder for a deep model that infers target type from FusionTrack.
% rcsSequence is reserved for the later deep model input.
%
% Current rule-based placeholder:
%   speed < 30 m/s      -> ship, code 4
%   speed < 250 m/s     -> non-fighter, code 2
%   speed >= 250 m/s and altitude > 1000 m -> fighter, code 1
%   speed >= 250 m/s and altitude <= 1000 m -> missile, code 3
%
% conf is a placeholder for the model softmax confidence.

    if isempty(fusionTrack)
        modelOutput = struct('type', [], 'conf', [], 'rcs', []);
        return;
    end

    if nargin < 2
        rcsSequence = [];
    end

    latestTrack = latestTrackSample(fusionTrack);

    speed = getFieldOrDefault(latestTrack, 'speed_ms', []);
    altitude = getFieldOrDefault(latestTrack, 'altitude_m', []);

    if isempty(speed)
        modelOutput = struct('type', [], 'conf', [], 'rcs', rcsSequence);
        return;
    end

    if speed < 30
        typeCode = 4;
    elseif speed < 250
        typeCode = 2;
    elseif ~isempty(altitude) && altitude > 1000
        typeCode = 1;
    else
        typeCode = 3;
    end

    modelOutput = struct();
    modelOutput.type = typeCode;
    modelOutput.conf = 0.5;
    modelOutput.rcs = rcsSequence;
end

function value = getFieldOrDefault(s, fieldName, defaultValue)
    if isfield(s, fieldName)
        value = s.(fieldName);
    else
        value = defaultValue;
    end
end
