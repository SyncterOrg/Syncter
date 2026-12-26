package org.syncter.app

import android.app.Activity
import android.os.Build
import android.os.CancellationSignal
import androidx.core.content.ContextCompat
import androidx.credentials.CreateCredentialResponse
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialNoCreateOptionException
import androidx.credentials.exceptions.CreateCredentialProviderConfigurationException
import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialProviderConfigurationException
import androidx.credentials.exceptions.GetCredentialUnsupportedException
import androidx.credentials.exceptions.NoCredentialException
import androidx.credentials.exceptions.domerrors.DomError
import androidx.credentials.exceptions.domerrors.InvalidStateError
import androidx.credentials.exceptions.domerrors.NotAllowedError
import androidx.credentials.exceptions.domerrors.SecurityError
import androidx.credentials.exceptions.publickeycredential.CreatePublicKeyCredentialDomException
import androidx.credentials.exceptions.publickeycredential.GetPublicKeyCredentialDomException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// The system's passkey prompt. Android takes and answers WebAuthn JSON as it is.
class PasskeyChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private var cancellation: CancellationSignal? = null

    init {
        MethodChannel(messenger, "org.syncter/passkeys").setMethodCallHandler { call, result ->
            val options = call.arguments as? String
            when {
                call.method == "cancel" -> {
                    cancellation?.cancel()
                    result.success(null)
                }
                options == null -> result.notImplemented()
                Build.VERSION.SDK_INT < Build.VERSION_CODES.P ->
                    result.error(NO_PROVIDER, "Passkeys need Android 9", null)
                call.method == "register" -> register(options, result)
                call.method == "authenticate" -> authenticate(options, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun register(options: String, result: MethodChannel.Result) {
        CredentialManager.create(activity).createCredentialAsync(
            activity,
            CreatePublicKeyCredentialRequest(options),
            CancellationSignal().also { cancellation = it },
            ContextCompat.getMainExecutor(activity),
            object : CredentialManagerCallback<CreateCredentialResponse, CreateCredentialException> {
                override fun onResult(response: CreateCredentialResponse) =
                    result.success((response as CreatePublicKeyCredentialResponse).registrationResponseJson)

                override fun onError(e: CreateCredentialException) {
                    val code = when (e) {
                        is CreateCredentialCancellationException -> CANCELLED
                        is CreatePublicKeyCredentialDomException -> codeOf(e.domError)
                        is CreateCredentialNoCreateOptionException,
                        is CreateCredentialProviderConfigurationException,
                        is CreateCredentialUnsupportedException -> NO_PROVIDER
                        else -> FAILED
                    }
                    result.error(code, "${e.type}: ${e.errorMessage}", null)
                }
            },
        )
    }

    private fun authenticate(options: String, result: MethodChannel.Result) {
        CredentialManager.create(activity).getCredentialAsync(
            activity,
            GetCredentialRequest(listOf(GetPublicKeyCredentialOption(options))),
            CancellationSignal().also { cancellation = it },
            ContextCompat.getMainExecutor(activity),
            object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                override fun onResult(response: GetCredentialResponse) =
                    result.success((response.credential as PublicKeyCredential).authenticationResponseJson)

                override fun onError(e: GetCredentialException) {
                    val code = when (e) {
                        is GetCredentialCancellationException -> CANCELLED
                        is NoCredentialException -> "passkey_not_on_device"
                        is GetPublicKeyCredentialDomException -> codeOf(e.domError)
                        is GetCredentialProviderConfigurationException,
                        is GetCredentialUnsupportedException -> NO_PROVIDER
                        else -> FAILED
                    }
                    result.error(code, "${e.type}: ${e.errorMessage}", null)
                }
            },
        )
    }

    private fun codeOf(error: DomError) = when (error) {
        // The server's domain does not name this app in its assetlinks.json.
        is SecurityError -> "passkey_app_not_linked"
        is InvalidStateError -> "passkey_exists"
        // As in a browser: the person closed the prompt, or it timed out.
        is NotAllowedError -> CANCELLED
        else -> FAILED
    }

    private companion object {
        const val CANCELLED = "cancelled"
        const val NO_PROVIDER = "passkey_no_provider"
        const val FAILED = "passkey_prompt_failed"
    }
}
