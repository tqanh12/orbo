import SwiftUI

struct LoginView: View {
    var done: () -> Void
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Orbo").font(.largeTitle.bold()).foregroundColor(.white)
            TextField("Email", text: $email)
                .textInputAutocapitalization(.never).keyboardType(.emailAddress)
                .padding().background(Color.white.opacity(0.08)).cornerRadius(10)
            SecureField("Password", text: $password)
                .padding().background(Color.white.opacity(0.08)).cornerRadius(10)
            Button(action: done) {
                Text("Sign in").bold().frame(maxWidth: .infinity).padding()
                    .background(Theme.accent).foregroundColor(.white).cornerRadius(10)
            }
        }
        .frame(maxWidth: 380).padding(24)
    }
}
