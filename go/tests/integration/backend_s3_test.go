package integration

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func TestS3Backend(t *testing.T) {
	helpers.EnsureService(t, "minio")
	prefix := helpers.RandomName("syncter-test-s3")

	suite := &BackendTestSuite{
		Name:       "s3-minio",
		RemoteName: "test-s3-minio",
		BasePath:   "",
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-s3-minio", helpers.S3Config("", prefix))
		},
	}

	suite.Run(t)
}

func TestS3WithBucket(t *testing.T) {
	helpers.EnsureService(t, "minio")
	bucketName := helpers.RandomName("bucket-")
	prefix := helpers.RandomName("syncter-s3-prefix")

	suite := &BackendTestSuite{
		Name:       "s3-minio-with-bucket",
		RemoteName: "test-s3-bucket",
		BasePath:   "",
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-s3-bucket", helpers.S3Config(bucketName, ""))
		},
	}

	suite.Run(t)

	// Also test with prefix
	_ = prefix
	t.Run("WithPrefix", func(t *testing.T) {
		suite2 := &BackendTestSuite{
			Name:       "s3-minio-prefix",
			RemoteName: "test-s3-prefix",
			BasePath:   "",
			ConfigureFn: func(t *testing.T) {
				helpers.ConfigureAndCleanup(t, "test-s3-prefix", helpers.S3Config(bucketName, prefix))
			},
		}
		suite2.Run(t)
	})
}

func TestS3AsCloudflareR2(t *testing.T) {
	helpers.EnsureService(t, "minio")
	bucketName := helpers.RandomName("r2-bucket-")
	prefix := helpers.RandomName("r2-prefix")

	suite := &BackendTestSuite{
		Name:       "s3-as-r2",
		RemoteName: "test-s3-r2",
		BasePath:   "",
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-s3-r2", helpers.S3ConfigR2(bucketName, prefix))
		},
	}

	suite.Run(t)
}
