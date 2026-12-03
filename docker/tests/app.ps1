param($LambdaInput, $LambdaContext)
if ($LambdaInput.value -eq 'fail') { throw 'fixture failure' }
@{id=$LambdaContext.AwsRequestId; n=$LambdaInput.value.Length}
