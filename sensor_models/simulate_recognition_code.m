function value = simulate_recognition_code(truthCode, allowedCodes, correctProbability)
% SIMULATE_RECOGNITION_CODE Generate a sensor-reported recognition code.
%
% The sensor reports the true code with correctProbability when the true
% code is in its reportable set. Otherwise, it reports one of the other
% reportable codes or 0 (unknown).

    if isempty(allowedCodes)
        value = [];
        return;
    end

    allowedCodes = unique([allowedCodes(:)', 0], 'stable');

    if any(allowedCodes == truthCode) && rand() <= correctProbability
        value = truthCode;
        return;
    end

    candidates = allowedCodes(allowedCodes ~= truthCode);

    if isempty(candidates)
        value = 0;
    else
        value = candidates(randi(numel(candidates)));
    end
end
