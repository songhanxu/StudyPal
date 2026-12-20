import Foundation
import llama

actor LocalModel {
    static let maxInputCharacters = 18_000
    private static let contextLimit = 8_192
    private static let batchSize = 256

    private let file: URL
    private var weights: Weights?

    init(file: URL) {
        self.file = file
    }

    func generate(_ request: CoachRequest) throws -> String {
        try generate(request, onDelta: nil)
    }

    func generate(_ request: CoachRequest, onDelta: (@Sendable (String) -> Void)?) throws -> String {
        try Task.checkCancellation()
        guard !request.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              request.input.count <= Self.maxInputCharacters else { throw CoachError.inputSize }

        let model = try weights ?? Weights(file: file)
        weights = model
        let prompt = """
            <|im_start|>system
            你是「学伴」端侧学习教练，善于用清晰的中文讲解任意学科知识并引导练习。
            \(Self.escapeChatMarkers(request.instruction))<|im_end|>
            <|im_start|>user
            \(Self.escapeChatMarkers(request.input))<|im_end|>
            <|im_start|>assistant

            """
        var tokens = try tokenize(prompt, vocab: model.vocab)
        let outputLimit = request.maxOutputTokens ?? 1_024
        let required = tokens.count + outputLimit
        guard required <= Self.contextLimit else { throw CoachError.contextLimit }

        var contextParams = llama_context_default_params()
        contextParams.n_ctx = UInt32(((required + 511) / 512) * 512)
        contextParams.n_batch = UInt32(Self.batchSize)
        contextParams.n_ubatch = UInt32(Self.batchSize)
        let threads = Int32(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount - 1)))
        contextParams.n_threads = threads
        contextParams.n_threads_batch = threads
        guard let context = llama_init_from_model(model.pointer, contextParams) else { throw CoachError.modelLoad }
        defer { llama_free(context) }

        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw CoachError.inference
        }
        defer { llama_sampler_free(sampler) }
        let grammar = request.grammar.flatMap { llama_sampler_init_grammar(model.vocab, $0, "root") }
        guard request.grammar == nil || grammar != nil else { throw CoachError.inference }
        defer { if let grammar { llama_sampler_free(grammar) } }
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(128, 1.1, 0.04, 0))
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(25))
        llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.85, 1))
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.45))
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.max))

        try tokens.withUnsafeMutableBufferPointer { buffer in
            for start in stride(from: 0, to: buffer.count, by: Self.batchSize) {
                try Task.checkCancellation()
                let count = min(Self.batchSize, buffer.count - start)
                let batch = llama_batch_get_one(buffer.baseAddress?.advanced(by: start), Int32(count))
                guard llama_decode(context, batch) == 0 else { throw CoachError.inference }
            }
        }

        var bytes = [UInt8]()
        var emittedUTF8Count = 0
        var piece = [CChar](repeating: 0, count: 128)
        let vocabCount = Int(llama_vocab_n_tokens(model.vocab))
        var candidates = [llama_token_data](repeating: .init(), count: vocabCount)
        for index in 0..<outputLimit {
            try Task.checkCancellation()
            var token = try sample(context: context, sampler: sampler, grammar: grammar, candidates: &candidates)
            if llama_vocab_is_eog(model.vocab, token) {
                let output = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !output.isEmpty else { throw CoachError.response }
                return output
            }
            var length = llama_token_to_piece(model.vocab, token, &piece, Int32(piece.count), 0, false)
            if length < 0 {
                piece = [CChar](repeating: 0, count: Int(-length))
                length = llama_token_to_piece(model.vocab, token, &piece, Int32(piece.count), 0, false)
            }
            guard length > 0 else { throw CoachError.inference }
            bytes.append(contentsOf: piece.prefix(Int(length)).map { UInt8(bitPattern: $0) })
            if let onDelta {
                let slice = Array(bytes[emittedUTF8Count...])
                if let valid = String(bytes: slice, encoding: .utf8), !valid.isEmpty {
                    emittedUTF8Count = bytes.count
                    onDelta(valid)
                }
            }
            if index + 1 < outputLimit {
                try withUnsafeMutablePointer(to: &token) { pointer in
                    guard llama_decode(context, llama_batch_get_one(pointer, 1)) == 0 else {
                        throw CoachError.inference
                    }
                }
            }
        }
        throw CoachError.outputLimit
    }

    func unload() {
        weights = nil
    }

    private func sample(context: OpaquePointer, sampler: UnsafeMutablePointer<llama_sampler>,
                        grammar: UnsafeMutablePointer<llama_sampler>?,
                        candidates: inout [llama_token_data]) throws -> llama_token {
        guard let grammar else { return llama_sampler_sample(sampler, context, -1) }
        guard let logits = llama_get_logits_ith(context, -1) else { throw CoachError.inference }

        func select(filter: Bool) throws -> llama_token {
            for index in candidates.indices {
                candidates[index] = llama_token_data(id: Int32(index), logit: logits[index], p: 0)
            }
            return try candidates.withUnsafeMutableBufferPointer { buffer in
                var options = llama_token_data_array(data: buffer.baseAddress, size: buffer.count, selected: -1, sorted: false)
                if filter { llama_sampler_apply(grammar, &options) }
                llama_sampler_apply(sampler, &options)
                guard options.selected >= 0, let data = options.data, data[Int(options.selected)].logit.isFinite else {
                    throw CoachError.inference
                }
                return data[Int(options.selected)].id
            }
        }

        // Most sampled tokens already fit the output schema. Check one candidate before
        // walking the full vocabulary, then resample when the grammar rejects it.
        var token = try select(filter: false)
        var candidate = llama_token_data(id: token, logit: 0, p: 0)
        withUnsafeMutablePointer(to: &candidate) { pointer in
            var options = llama_token_data_array(data: pointer, size: 1, selected: -1, sorted: true)
            llama_sampler_apply(grammar, &options)
        }
        if !candidate.logit.isFinite { token = try select(filter: true) }
        llama_sampler_accept(grammar, token)
        llama_sampler_accept(sampler, token)
        return token
    }

    private static func escapeChatMarkers(_ text: String) -> String {
        text.replacingOccurrences(of: "<|", with: "＜|")
    }

    private func tokenize(_ prompt: String, vocab: OpaquePointer) throws -> [llama_token] {
        let length = Int32(prompt.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 1)
        let count = llama_tokenize(vocab, prompt, length, &tokens, Int32(tokens.count), false, true)
        guard count > 0 else { throw CoachError.contextLimit }
        return Array(tokens.prefix(Int(count)))
    }

    private final class Weights {
        private static let backend: Void = {
            llama_log_set({ _, _, _ in }, nil)
            llama_backend_init()
        }()

        let pointer: OpaquePointer
        let vocab: OpaquePointer

        init(file: URL) throws {
            _ = Self.backend
            var params = llama_model_default_params()
            #if targetEnvironment(simulator)
            let accelerated: OpaquePointer? = nil
            #else
            params.n_gpu_layers = 99
            let accelerated = llama_model_load_from_file(file.path, params)
            #endif

            var noGPU: ggml_backend_dev_t?
            guard let model = accelerated ?? withUnsafeMutablePointer(to: &noGPU, { devices in
                params.devices = devices
                params.n_gpu_layers = 0
                return llama_model_load_from_file(file.path, params)
            }) else { throw CoachError.modelLoad }
            guard let vocab = llama_model_get_vocab(model) else {
                llama_model_free(model)
                throw CoachError.modelLoad
            }
            self.pointer = model
            self.vocab = vocab
        }

        deinit {
            llama_model_free(pointer)
        }
    }
}
