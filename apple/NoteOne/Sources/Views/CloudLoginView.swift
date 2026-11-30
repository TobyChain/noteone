import SwiftUI

struct CloudLoginView: View {
    @EnvironmentObject private var localSession: LocalSessionService
    @State private var server = LocalSessionService.defaultServer
    @State private var username = ""
    @State private var password = ""
    @State private var registering = false
    @State private var showServer = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case username, password }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "cloud")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(Color.accent)
                    Text(L("壹识云", "Cloud Library"))
                        .font(.largeTitle.bold())
                    Text(L("登录后，在各台设备同步你的笔记。已有账号可离线读取这台设备的缓存。", "Sign in to sync your notes across devices. A saved account can read this device's cache offline."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Picker(L("账号操作", "Account action"), selection: $registering) {
                    Text(L("登录", "Sign In")).tag(false)
                    Text(L("注册", "Create Account")).tag(true)
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 14) {
                    TextField(L("用户名", "Username"), text: $username)
                        .textContentType(.username)
                        .focused($focusedField, equals: .username)
                        .onSubmit { focusedField = .password }
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                    SecureField(L("密码", "Password"), text: $password)
                        .textContentType(registering ? .newPassword : .password)
                        .focused($focusedField, equals: .password)
                        .onSubmit { submit() }
                    if registering {
                        Text(L("请设置用户名和密码，用于各台设备登录。", "Choose a username and password to sign in on your devices."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .textFieldStyle(.roundedBorder)

                DisclosureGroup(L("云服务器", "Cloud Server"), isExpanded: $showServer) {
                    TextField("https://benyg7877.cc", text: $server)
                        .textFieldStyle(.roundedBorder)
                        .padding(.top, 8)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                    Text(L("切换服务器后，使用该服务器上的账号登录。", "Sign in with an account from the selected server."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)

                if let error = localSession.authenticationError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(Color.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button(action: submit) {
                    HStack(spacing: 8) {
                        if localSession.isAuthenticating { ProgressView().controlSize(.small) }
                        Text(registering ? L("创建账号", "Create Account") : L("登录", "Sign In"))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .disabled(localSession.isAuthenticating || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)

                Text(L("已有本机资料保持在原目录中，可登录后从设置导入 ZIP 备份。", "Existing local data stays in its original folder. After signing in, import a ZIP backup from Settings."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(32)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
            .disabled(localSession.isAuthenticating)
        }
        .task {
            server = localSession.server
            showServer = server != LocalSessionService.defaultServer
            focusedField = .username
        }
    }

    /// Sends the entered credentials once and clears the password after completion.
    private func submit() {
        guard !localSession.isAuthenticating, !username.isEmpty, !password.isEmpty else { return }
        focusedField = nil
        Task {
            await localSession.authenticate(server: server, username: username, password: password, registering: registering)
            password = ""
        }
    }
}
