function [recognitionResults, recognitionTruth, recognitionAccuracy] = ...
    collectRecognitionAccuracyFromIdentityHistory(identityHistory, includeSamples)
% COLLECTRECOGNITIONACCURACYFROMIDENTITYHISTORY 汇总逐帧识别准确率。
%
% includeSamples=true 时保留兼容的完整识别结果/真值输出；false 时只返回
% 准确率，避免长时仿真在收尾阶段复制数十万条重复结构体样本。

    if nargin < 2 || isempty(includeSamples)
        includeSamples = true;
    end
    includeSamples = logical(includeSamples);

    recognitionResults = [];
    recognitionTruth = [];
    attributes = {'type', 'friendfoe', 'military', 'interClass'};
    correctCounts = zeros(1, numel(attributes));
    sampleCount = 0;

    if isempty(identityHistory)
        recognitionAccuracy = make_accuracy(attributes, correctCounts, sampleCount);
        return;
    end

    if includeSamples
        resultChunks = cell(numel(identityHistory), 1);
        truthChunks = cell(numel(identityHistory), 1);
        hasChunk = false(numel(identityHistory), 1);
    end

    for k = 1:numel(identityHistory)
        identity = identityHistory{k};
        if isempty(identity) || ~isstruct(identity)
            continue;
        end

        valid = false(1, numel(identity));
        for i = 1:numel(identity)
            valid(i) = isfield(identity(i), 'recognition_v2') && ...
                ~isempty(identity(i).recognition_v2) && ...
                isfield(identity(i), 'recognitionTruth_v2') && ...
                ~isempty(identity(i).recognitionTruth_v2);
            if ~valid(i)
                continue;
            end

            result = identity(i).recognition_v2;
            truth = identity(i).recognitionTruth_v2;
            % v2 接口每条融合航迹均为标量结构体；防御性地按共同长度处理。
            pairCount = min(numel(result), numel(truth));
            for pairIndex = 1:pairCount
                sampleCount = sampleCount + 1;
                for attrIndex = 1:numel(attributes)
                    attribute = attributes{attrIndex};
                    if isequal(field_or_empty(result(pairIndex), attribute), ...
                            field_or_empty(truth(pairIndex), attribute))
                        correctCounts(attrIndex) = correctCounts(attrIndex) + 1;
                    end
                end
            end
        end

        if includeSamples && any(valid)
            % 每帧最多几十个航迹，按帧缓存后一次拼接，避免逐样本 O(N^2) 扩容。
            resultChunks{k} = [identity(valid).recognition_v2];
            truthChunks{k} = [identity(valid).recognitionTruth_v2];
            hasChunk(k) = true;
        end
    end

    if includeSamples && any(hasChunk)
        recognitionResults = [resultChunks{hasChunk}];
        recognitionTruth = [truthChunks{hasChunk}];
    end
    recognitionAccuracy = make_accuracy(attributes, correctCounts, sampleCount);
end

function accuracy = make_accuracy(attributes, correctCounts, sampleCount)
    accuracy = struct();
    accuracy.nResults = sampleCount;
    accuracy.nTruth = sampleCount;
    accuracy.nSamples = sampleCount;
    accuracy.attributes = attributes;

    for attrIndex = 1:numel(attributes)
        attribute = attributes{attrIndex};
        accuracy.(attribute) = struct('correct', correctCounts(attrIndex), ...
            'total', sampleCount, 'accuracy', NaN);
        if sampleCount > 0
            accuracy.(attribute).accuracy = correctCounts(attrIndex) / sampleCount;
        end
    end
end

function value = field_or_empty(data, fieldName)
    value = [];
    if isstruct(data) && isfield(data, fieldName)
        value = data.(fieldName);
    end
end
