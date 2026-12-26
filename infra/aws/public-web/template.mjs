import { documents, publicDocument } from "./routes.mjs";

const ref = Ref => ({ Ref });
const attr = (name, field) => ({ "Fn::GetAtt": [name, field] });
const resource = (type, Properties) => ({ Type: "AWS::CloudFront::" + type, Properties });
const name = suffix => ({ "Fn::Sub": "${AWS::StackName}-" + suffix });

export function template(id) {
  const route = `import cf from 'cloudfront';
${publicDocument.toString()}
function handler(event) {
  var request = event.request;
  if (request.headers.host.value !== 'swiftregistry.io') return { statusCode: 403 };
  if (publicDocument(request, ${JSON.stringify(documents)})) {
    request.uri = '/html' + request.uri + '.html';
    cf.selectRequestOriginById('PublicObjects');
  } else {
    cf.updateRequestOrigin({hostHeader: 'swiftregistry.io'});
  }
  return request;
}`;
  const security = {
    StrictTransportSecurity: { AccessControlMaxAgeSec: ref("HstsSeconds"), IncludeSubdomains: true, Override: false },
    ContentTypeOptions: { Override: true }, FrameOptions: { FrameOption: "DENY", Override: true },
    ReferrerPolicy: { ReferrerPolicy: "strict-origin-when-cross-origin", Override: false },
  };
  const common = {
    ViewerProtocolPolicy: "https-only", Compress: true,
    ResponseHeadersPolicyId: ref("Security"),
  };
  const policy = (label, ttl) => resource("CachePolicy", { CachePolicyConfig: {
    Name: name(label), MinTTL: 0, DefaultTTL: ttl, MaxTTL: ttl,
    ParametersInCacheKeyAndForwardedToOrigin: {
      CookiesConfig: { CookieBehavior: "none" }, HeadersConfig: { HeaderBehavior: "none" },
      QueryStringsConfig: { QueryStringBehavior: "none" },
      EnableAcceptEncodingGzip: ttl > 0, EnableAcceptEncodingBrotli: ttl > 0,
    },
  } });
  return {
    AWSTemplateFormatVersion: "2010-09-09",
    Parameters: {
      PublicOrigin: { Type: "String", Description: "Separate DNS name for the existing HTTPS Caddy ingress, never the CDN alias" },
      CertificateArn: { Type: "String", Description: "ACM certificate for swiftregistry.io in us-east-1" },
      HstsSeconds: { Type: "Number", MinValue: 1 },
    },
    Resources: {
      Bucket: {
        Type: "AWS::S3::Bucket", DeletionPolicy: "Retain", UpdateReplacePolicy: "Retain",
        Properties: {
          OwnershipControls: { Rules: [{ ObjectOwnership: "BucketOwnerEnforced" }] },
          PublicAccessBlockConfiguration: { BlockPublicAcls: true, BlockPublicPolicy: true, IgnorePublicAcls: true, RestrictPublicBuckets: true },
          BucketEncryption: { ServerSideEncryptionConfiguration: [{ ServerSideEncryptionByDefault: { SSEAlgorithm: "AES256" } }] },
        },
      },
      ReadOnly: { Type: "AWS::S3::BucketPolicy", Properties: {
        Bucket: ref("Bucket"), PolicyDocument: { Version: "2012-10-17", Statement: [{
          Effect: "Allow", Principal: { Service: "cloudfront.amazonaws.com" }, Action: "s3:GetObject",
          Resource: { "Fn::Sub": "${Bucket.Arn}/releases/" + id + "/*" },
          Condition: { StringEquals: { "AWS:SourceArn": { "Fn::Sub": "arn:${AWS::Partition}:cloudfront::${AWS::AccountId}:distribution/${Distribution}" } } },
        }] },
      } },
      Access: resource("OriginAccessControl", { OriginAccessControlConfig: {
        Name: name("oac"), OriginAccessControlOriginType: "s3", SigningBehavior: "always", SigningProtocol: "sigv4",
      } }),
      Security: resource("ResponseHeadersPolicy", { ResponseHeadersPolicyConfig: {
        Name: name("security"),
        SecurityHeadersConfig: security,
        RemoveHeadersConfig: { Items: [{ Header: "Server" }] },
      } }),
      Documents: resource("ResponseHeadersPolicy", { ResponseHeadersPolicyConfig: {
        Name: name("documents"), SecurityHeadersConfig: security,
        CustomHeadersConfig: { Items: [{ Header: "Cache-Control", Value: "private, no-store", Override: true }] },
        RemoveHeadersConfig: { Items: [{ Header: "Server" }] },
      } }),
      Route: resource("Function", {
        Name: name("public"), AutoPublish: true, FunctionCode: route,
        FunctionConfig: { Comment: "Public document allowlist", Runtime: "cloudfront-js-2.0" },
      }),
      NoCache: policy("no-cache", 0), Assets: policy("assets", 86400),
      Distribution: resource("Distribution", { DistributionConfig: {
        Enabled: false, Aliases: ["swiftregistry.io"], Comment: "Optional public web " + id,
        ViewerCertificate: { AcmCertificateArn: ref("CertificateArn"), SslSupportMethod: "sni-only", MinimumProtocolVersion: "TLSv1.2_2021" },
        Origins: [
          { Id: "Web", DomainName: ref("PublicOrigin"), CustomOriginConfig: { OriginProtocolPolicy: "https-only", OriginSSLProtocols: ["TLSv1.2"] } },
          { Id: "PublicObjects", DomainName: attr("Bucket", "RegionalDomainName"), OriginPath: "/releases/" + id,
            OriginAccessControlId: ref("Access"), S3OriginConfig: { OriginAccessIdentity: "" } },
        ],
        DefaultCacheBehavior: {
          ...common, ResponseHeadersPolicyId: ref("Documents"), TargetOriginId: "Web", CachePolicyId: ref("NoCache"),
          OriginRequestPolicyId: "b689b0a8-53d0-40ab-baf2-68738e2966ac", // AllViewerExceptHostHeader
          AllowedMethods: ["GET", "HEAD", "OPTIONS", "POST", "PUT", "PATCH", "DELETE"],
          FunctionAssociations: [{ EventType: "viewer-request", FunctionARN: attr("Route", "FunctionARN") }],
        },
        CacheBehaviors: ["/_next/static/*", "/fonts/*", "/brand/*"].map(PathPattern => ({
          ...common, PathPattern, TargetOriginId: "PublicObjects", CachePolicyId: ref("Assets"), AllowedMethods: ["GET", "HEAD"],
        })),
        CustomErrorResponses: [400, 403, 404, 405, 414, 416, 500, 501, 502, 503, 504].map(ErrorCode => ({ ErrorCode, ErrorCachingMinTTL: 0 })),
      } }),
    },
  };
}
