import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @AppStorage("ps3_ip") private var ps3IP: String = "192.168.1.50"
    @AppStorage("ps3_path") private var remotePath: String = "/dev_hdd0/packages/"
    
    @State private var selectedFileURL: URL?
    @State private var isPickerPresented = false
    @State private var isUploading = false
    @State private var progress: Double = 0.0
    @State private var statusMessage: String = "Pronto para enviar."
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Servidor FTP (PS3)")) {
                    TextField("IP do PS3 (ex: 192.168.1.50)", text: $ps3IP)
                        .keyboardType(.decimalPad)
                    TextField("Pasta de destino", text: $remotePath)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
                
                Section(header: Text("Arquivo")) {
                    Button(action: { isPickerPresented = true }) {
                        HStack {
                            Image(systemName: "doc.badge.plus")
                            Text(selectedFileURL?.lastPathComponent ?? "Selecionar arquivo .pkg")
                        }
                    }
                    .disabled(isUploading)
                }
                
                Section(header: Text("Transferência")) {
                    if isUploading {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: progress)
                            Text("Enviando: \(Int(progress * 100))%")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    Button(action: startFTPUpload) {
                        HStack {
                            Spacer()
                            Text(isUploading ? "Transferindo..." : "Enviar via FTP")
                                .bold()
                            Spacer()
                        }
                    }
                    .disabled(selectedFileURL == nil || ps3IP.isEmpty || isUploading)
                }
                
                Section(header: Text("Status")) {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("iftp")
            .fileImporter(
                isPresented: $isPickerPresented,
                allowedContentTypes: [UTType.data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    selectedFileURL = urls.first
                    statusMessage = "Selecionado: \(urls.first?.lastPathComponent ?? "")"
                case .failure(let error):
                    statusMessage = "Erro: \(error.localizedDescription)"
                }
            }
        }
    }
    
    func startFTPUpload() {
        guard let fileURL = selectedFileURL else { return }
        
        isUploading = true
        progress = 0.0
        statusMessage = "Conectando a \(ps3IP)..."
        
        DispatchQueue.global(qos: .userInitiated).async {
            let accessing = fileURL.startAccessingSecurityScopedResource()
            defer {
                if accessing { fileURL.stopAccessingSecurityScopedResource() }
            }
            
            let cleanPath = remotePath.hasSuffix("/") ? remotePath : "\(remotePath)/"
            let encodedFilename = fileURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileURL.lastPathComponent
            let ftpString = "ftp://\(ps3IP)\(cleanPath)\(encodedFilename)"
            
            guard let ftpURL = URL(string: ftpString),
                  let inputStream = InputStream(url: fileURL) else {
                DispatchQueue.main.async {
                    self.statusMessage = "URL FTP inválida ou erro ao ler arquivo."
                    self.isUploading = false
                }
                return
            }
            
            let fileAttributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
            let totalBytes = (fileAttributes?[.size] as? Int64) ?? 1
            
            var cfStream: Unmanaged<CFWriteStream>?
            cfStream = CFWriteStreamCreateWithFTPURL(nil, ftpURL as CFURL)
            
            guard let writeStream = cfStream?.takeRetainedValue() else {
                DispatchQueue.main.async {
                    self.statusMessage = "Falha ao criar conexão FTP."
                    self.isUploading = false
                }
                return
            }
            
            let outputStream = writeStream as OutputStream
            outputStream.open()
            inputStream.open()
            
            let bufferSize = 32768
            var buffer = [UInt8](repeating: 0, count: bufferSize)
            var totalSent: Int64 = 0
            
            while inputStream.hasBytesAvailable {
                let bytesRead = inputStream.read(&buffer, maxLength: bufferSize)
                if bytesRead < 0 {
                    DispatchQueue.main.async {
                        self.statusMessage = "Erro ao ler arquivo local."
                        self.isUploading = false
                    }
                    break
                } else if bytesRead == 0 {
                    break
                }
                
                var bytesWrittenTotal = 0
                while bytesWrittenTotal < bytesRead {
                    let written = buffer.withUnsafeBytes { ptr -> Int in
                        guard let baseAddress = ptr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return -1 }
                        return outputStream.write(baseAddress.advanced(by: bytesWrittenTotal), maxLength: bytesRead - bytesWrittenTotal)
                    }
                    
                    if written <= 0 {
                        DispatchQueue.main.async {
                            self.statusMessage = "Erro de rede: conexão recusada pelo PS3."
                            self.isUploading = false
                        }
                        inputStream.close()
                        outputStream.close()
                        return
                    }
                    bytesWrittenTotal += written
                }
                
                totalSent += Int64(bytesRead)
                let currentProgress = Double(totalSent) / Double(totalBytes)
                DispatchQueue.main.async {
                    self.progress = currentProgress
                }
            }
            
            inputStream.close()
            outputStream.close()
            
            DispatchQueue.main.async {
                if self.isUploading {
                    self.progress = 1.0
                    self.statusMessage = "Concluído! Salvo em \(cleanPath)"
                    self.isUploading = false
                }
            }
        }
    }
}
