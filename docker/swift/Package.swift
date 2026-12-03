// swift-tools-version:6.2
import PackageDescription

let package = Package(name: "App", dependencies: [
    .package(url: "https://github.com/awslabs/swift-aws-lambda-runtime.git", exact: "3.0.3")
], targets: [
    .executableTarget(name: "App", dependencies: [
        .product(name: "AWSLambdaRuntime", package: "swift-aws-lambda-runtime")
    ])
])
