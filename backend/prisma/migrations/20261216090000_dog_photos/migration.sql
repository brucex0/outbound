CREATE TABLE "DogPhoto" (
    "dogId" TEXT NOT NULL,
    "jpeg" BYTEA NOT NULL,
    "revision" TEXT NOT NULL,
    CONSTRAINT "DogPhoto_pkey" PRIMARY KEY ("dogId"),
    CONSTRAINT "DogPhoto_dogId_fkey" FOREIGN KEY ("dogId") REFERENCES "Dog"("id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "DogPhoto_jpeg_size" CHECK (octet_length("jpeg") BETWEEN 1 AND 262144)
);
