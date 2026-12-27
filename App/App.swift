import SwiftUI

@main
struct TradutorApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 16) {
                Text("Teclado Tradutor").font(.title.bold())
                Text("Ajustes > Geral > Teclado > Teclados > Adicionar Novo Teclado. Depois ative o Acesso Total.")
                    .multilineTextAlignment(.center)
                TestField()
                    // campo de teste
            }.padding()
        }
    }
}

struct TestField: View {
    @State private var text = ""
    var body: some View {
        TextField("Teste o teclado aqui", text: $text).textFieldStyle(.roundedBorder)
    }
}
