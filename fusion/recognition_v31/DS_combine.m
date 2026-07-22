function m_out = DS_combine(m_list)
% DS_combine
% D-S 证据组合规则

    if isempty(m_list)
        m_out = [];
        return;
    end

    m_out = m_list{1};

    for i = 2:length(m_list)

        m2 = m_list{i};

        if length(m_out) ~= length(m2)
            error('待融合 BPA 维度不一致。');
        end

        K = 0;
        m_new = zeros(size(m_out));

        uncertaintyIdx = length(m_out);

        for a = 1:length(m_out)
            for b = 1:length(m2)

                if a == uncertaintyIdx && b == uncertaintyIdx
                    idx = uncertaintyIdx;

                elseif a == uncertaintyIdx
                    idx = b;

                elseif b == uncertaintyIdx
                    idx = a;

                elseif a == b
                    idx = a;

                else
                    K = K + m_out(a) * m2(b);
                    continue;
                end

                m_new(idx) = m_new(idx) + m_out(a) * m2(b);
            end
        end

        if abs(1 - K) < eps
            error('证据完全冲突，无法进行 D-S 融合。');
        end

        m_out = m_new / (1 - K);
    end
end